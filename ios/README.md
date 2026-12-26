# 随行号 iOS 客户端

连接自建随行号服务的原生 SwiftUI App，支持 iPhone 和 iPad，最低 iOS／iPadOS 18。通话声音、短信和控制请求都直连用户自己的服务，App 不内置任何服务地址或账号。

当前版本见[首页](../README.md#版本)，源码版本以根目录 `Version.xcconfig` 为准。工程、target 和 scheme 名为 `Suixinghao`，Bundle ID 为 `com.junpo.suixinghao`。

## 连接服务

1. 先按[部署手册](../deploy/unraid/README.md)装好服务端。
2. 打开 `https://你的域名/voice-test/app-access/`，用管理账号为这台设备签发 App Key。Key 只显示一次，与网页密码、Unraid 管理 Key 都不同。
3. 在 App 设置里填服务地址 `https://你的域名`（可带端口，不要加 `/api` 或 `/voice-test`）和 App Key，点“连接并验证”。

点“断开”会清理当前会话和推送登记，并停止自动重连；地址和 Key 仍保留在本机，再点“连接并验证”即可恢复。

## 功能与行为

### 电话

- 拨号页固定预留三行联系人匹配，有没有结果都不改变键盘位置。号码为空时长按 0 输入 `+`；按住号码区可复制、粘贴。
- 底部有两个拨出按钮：“系统拨出”用手机自己的卡，“随行号拨出”用家里模块的卡。
- 其他 App 传来的号码只填入拨号页，由用户点击拨出。
- 11 位国内手机号自动补 `+86`，国际号码要以 `+` 和国家码开头。短号、座机、400／800 号码按原样拨出，不代表所有运营商都已验证。
- 接通前能听到模块提供的回铃或提示音，此时麦克风和录音都不工作。
- 通话中切换 Wi‑Fi 和蜂窝会自动重连，约 14 秒内连不上才结束通话。
- “声音设备”可选听筒、扬声器和已连接的蓝牙或有线耳机，“当前声音”按系统实际输出显示。切换失败或摘下耳机只提示，不挂断，可点“重试声音”。
- 通话页只在号码整号一致时显示联系人姓名。

### 短信

- 单条左滑直接删除；删除整个会话需要确认。删除的是服务器上的记录，所有设备同步，不能撤回已发出的短信。
- 新建短信支持国内手机号、`106` 平台号和国际号码；会话内还能回复短号等数字发送方。含字母的发送方不能回复。能否送达由运营商决定。
- 验证码在手机本地识别，可在会话里复制，也会直接显示在通知里；点按通知后复制到本机剪贴板，5 分钟失效。可在设置里关闭。
- 正文里的网页链接由 iOS 用默认浏览器或关联 App 打开。

### 通话记录、状态与提醒

- 底部标签为“历史、电话、短信、设置”，默认打开电话页。“历史”和“短信”角标分别显示未查看的未接来电数和未读短信数。
- 设置页显示 App 和服务端版本、SIM、信号质量、频段和服务往返时间；“连接历史”显示三段线路最近的在线情况。
- 服务端缺少本版 App 需要的功能时，设置页会显示一行“服务端有新版本”和升级链接，不弹窗，也不影响使用。
- 连续约 1 分钟连不上时提示“服务暂时连不上（NAS 可能离线）”，并继续自动重试。
- 锁屏来电时手机一时连不上服务，会边响铃边重试；5 秒仍没连上就结束响铃，在“历史”记一条未接并发通知，标明“手机没连上 NAS”。对方隐藏号码时显示“未知号码”。
- 来电时会另发一条普通通知，让已配对的 Apple Watch 提醒。手表不能接听或通话。

### iPad 的差异

- 没有“系统拨出”和听筒选项，默认用扬声器，不向手表发送提醒。
- 支持横屏和分屏，拨号盘保持单列居中。

锁屏来电依赖 PushKit、CallKit、APNs 和推送中继，开通方法见[开通锁屏推送](../docs/automatic-push.md)。未解决的问题见[已知限制](../docs/limitations.md)。

## 本地构建与检查

需要 macOS 和 Xcode 27，只用系统框架，不用安装第三方包。脚本默认使用 `/Applications/Xcode.app`，可用 `DEVELOPER_DIR` 指定另一份。在 `ios/` 目录运行：

```sh
./scripts/check.sh              # 用合成数据检查规则和逻辑
./scripts/build.sh              # 模拟器 Debug 构建
./scripts/build.sh --release    # 模拟器 Release 构建
```

不需要开发者账号，不会连接任何服务，产物在 `.build/`。也可以用 Xcode 打开 `Suixinghao.xcodeproj`，选 `Suixinghao` scheme 和模拟器运行。

用脚本构建时，关于页会显示源码提交；有未提交修改的显示 `-dirty`，直接用 Xcode 构建的显示“未关联”。

Debug 包提供只显示演示数据的启动参数，便于检查界面：`--preview-dialer=0…4`（匹配行数）、`--preview-call=1`（通话页）、`--preview-call=2`（展开键盘）、`--preview-messages`（可加 `--preview-sms-code`）、`--preview-settings`。

## 签名与归档

`scripts/archive.sh` 有三种用法：

| 命令 | 产物 | 用途 |
|---|---|---|
| `./scripts/archive.sh` | 未签名 Release 归档 | 本地检查，不能安装 |
| `SXH_DEVELOPMENT_TEAM=你的Team ./scripts/archive.sh --testing` | 开发签名 IPA（Debug、Sandbox 推送） | 装到自己的设备测试，允许未提交的修改 |
| `SXH_DEVELOPMENT_TEAM=你的Team ./scripts/archive.sh --signed` | 商店签名 IPA（Release、Production 推送） | TestFlight 和 App Store，要求源码干净且已提交 |

- 自行签名要换成自己的 Bundle ID，并准备证书、描述文件和推送权限。官方 App 的推送身份属于发布者，自签 App 不能使用官方中继，需要自己的 Apple 推送密钥，见 [apns-self-build.env.example](../deploy/unraid/examples/apns-self-build.env.example)。
- 脚本默认只用本机已有的签名资产。需要 Xcode 用已登录的账号补配 App ID 或描述文件时，加 `SXH_ALLOW_PROVISIONING_UPDATES=1`，这会访问 Apple 开发服务，并可能创建或更新签名资产。
- 脚本不上传、不安装，也不改服务器。同一路径已有归档时拒绝覆盖，可用 `SXH_BUILD_OUTPUT` 指定仓库外的输出目录。
- 归档目录里的 `source.json` 记录这次构建的源码、环境和文件 SHA‑256，用法见[来源证据](../docs/releasing.md#来源证据)。

## 实现说明

### 通话声音

- 通话中不更改 CallKit 类别或模式，也不新建音频引擎。设备变化时，同一引擎按新设备格式重装采音并重启。
- 蓝牙用优先输入切换，扬声器用输出覆盖。选听筒后声音仍在蓝牙时，临时关闭本次通话的蓝牙通话功能，再选蓝牙时恢复。
- 通话使用 iOS 系统语音处理（回声消除、降噪、自动增益），每秒核对播放速度，异常时重建声音通道。
- 对方声音经过抖动缓冲：攒 60 ms 开始播放，断流时淡出，积压有上限；对方停顿时补轻微舒适噪声。

### 通知服务扩展

工程有两个 target：App 和通知服务扩展 `SuixinghaoNotificationService`（`com.junpo.suixinghao.NotificationService`），共用 `Shared/` 目录和 App 的钥匙串访问组。

收到短信推送后，扩展用本机 App Key 向用户自己的服务读取最新会话（单次最多 8 秒），找到 10 分钟内的验证码才改写通知。任何失败都保留原通知。推送和中继里始终没有短信内容。

### 服务端版本提示

`Suixinghao/ServerCompatibility.swift` 内置本版用到的服务端功能、最低版本和已知最新服务端版本 `latest`。

- 服务端增加 App 可见的功能时，在功能表加一行并更新 `latest`。只影响中继的改动不加；只有自签直连 Apple 推送才需要的，标 `directPushOnly`。
- 发布 App 前须先在 GitHub 发布 `server-v<latest>`，否则升级链接打不开。

### 诊断

通话中自动采集数值音量、断流、设备类型和网络切换等数据，每 5 秒上传到用户自己的服务，不含声音、号码和地址。字段见 [API](../docs/API.md)，排查方法见[运行说明](../docs/operations.md#通话声音排查)。

## 本机数据

- 服务地址、App Key 和通话记录保存在 `ThisDeviceOnly` 钥匙串，不经 iCloud 同步。
- 通讯录只在内存里匹配，不上传；短信正文不做持久缓存。
- 连接历史保存在排除备份的本机目录，空闲联网时把诊断事件上传到用户自己的服务。
- `PrivacyInfo.xcprivacy` 声明了文件时间戳 API（`C617.1`），用于管理连接历史文件。

完整的数据流见[数据与隐私说明](../docs/privacy.md)。证书、描述文件、`.p8`、真实地址和 Key、日志和签名包都不得提交到仓库。
