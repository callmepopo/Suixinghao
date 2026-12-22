# 随行号 · Suixinghao

自托管的蜂窝电话与短信服务：在 Unraid 上连接一块 4G 模块（推荐移远 EC20，也支持 DJI 第一代 4G 模块 QDC507），使用网页完成基础验证，使用原生 iOS 随行号作为日常客户端。用户自行部署服务，在 App 中填写 HTTPS 根地址和该服务签发的 App Key。

> **使用前请了解**：支持两种模块，任选一种。**推荐移远 EC20。DJI 模块有自身缺陷，通话超过约 1 分钟后，大约每 80 秒对方会有 4–8 秒完全听不到你说话，本项目修不了**，只适合收发短信和短通话。对比见[先选硬件](#先选硬件)。

将家里的蜂窝通信模块接入自建服务，在 iPhone 或 iPad 上使用自己的号码收发短信、拨打和接听电话。网页用于验证部署，随行号 App 是日常使用入口。

> **App 0.2.2（build 81）已上架 App Store**，[App Store下载](https://apps.apple.com/us/app/id6820851330)（2026-12-06 核对 Apple 状态 `READY_FOR_SALE`）。0.2.2 支持 iPad，新增「历史」入口、未接来电角标、可点开的短信网页链接，以及信号质量、频段和 SIM／无信号提示（后三项需服务端 0.1.15 及以上）。[App 0.2.2 Release](https://github.com/callmepopo/Suixinghao/releases/tag/app-v0.2.2)

> **App 0.2.3（build 84）** 已通过外部 TestFlight 审核，外部测试组可直接更新；同一构建已于 2026-12-22 提交 App Store 正式审核，通过后自动上架。0.2.3 在通知里直接显示短信验证码，新增短信未读角标、NAS 不通时也能断开、服务端有新版本提示。[App 0.2.3 Release](https://github.com/callmepopo/Suixinghao/releases/tag/app-v0.2.3)

> **服务端 0.2.0（build 33）** 已发布：[server-v0.2.0](https://github.com/callmepopo/Suixinghao/releases/tag/server-v0.2.0)。**新增支持移远 EC20**，通话没有 DJI 模块的周期断声；换 USB 口不用改配置；拔插或更换 SIM 卡后自动恢复；通话录音总量上限可配置。现有 DJI 部署可直接升级，设置不用改。上一版 [server-v0.1.17](https://github.com/callmepopo/Suixinghao/releases/tag/server-v0.1.17) 支持通知显示验证码和 Unraid 7.3.4／7.4.1。

服务端0.1.14/build15新增默认官方中继，并保留0.1.13起的授权重新申请功能：允许用户主动解除后保留同一NAS实例身份重新申请，并在现有官方App中再次确认；旧凭据永久失效，发布者管理员撤销仍不可自行恢复。当时的安装包见[server-v0.1.14](https://github.com/callmepopo/Suixinghao/releases/tag/server-v0.1.14)，最新服务端见上方 server-v0.2.0。**已注册的中继域名继续可用，原凭证与授权不因新域名上线失效。新的默认中继地址是 `sxhpush.jphr.cc`；升级保留已有显式配置及自动授权原地址，不自动迁移。**

[自动推送：前提与开通步骤](docs/automatic-push.md) · [部署手册（给 AI 执行）](deploy/unraid/README.md) · [iOS 客户端](ios/README.md) · [接口规范](docs/API.md) · [已知限制](docs/limitations.md) · [问题反馈](https://github.com/callmepopo/Suixinghao/issues)

## App 和服务端怎么搭配

**正式版和测试版 App 用同一个服务端，装[最新的 `server-v`](https://github.com/callmepopo/Suixinghao/releases) 就行。** 同一个服务端可以同时给两种 App 用，不用分别部署。

| App | 从哪里装 | 建议的服务端 | 不升级服务端行不行 |
|---|---|---|---|
| 0.2.2（正式版） | App Store | 0.2.0 | 0.1.14 及以上可用；信号质量、频段和无信号提示需要 0.1.15 及以上 |
| 0.2.3（测试版） | TestFlight | 0.2.0 | 同上；服务端低于 0.1.15 时，App 设置页会提示有新版本 |

用移远 EC20 时，服务端必须是 0.2.0 及以上。服务端发布页标着 Pre-release，是因为 Latest 标记留给了 App Store 版 App，不表示它只能配测试版。

## 先选硬件

两种模块**任选一种，插一块就够**。App 和服务端程序完全相同，App 都是填服务地址和 App Key；差别只在服务端的部署步骤。

| | 移远 EC20（推荐） | DJI 第一代 4G 模块 QDC507（备选） |
|---|---|---|
| 长时间通话 | 实测没有周期断声 | **严重受影响**：约每 80 秒，对方 4–8 秒听不到你 |
| 短信、验证码、来电提醒、1 分钟内的短通话 | 正常 | 正常 |
| 大致价格 | 约 50 元（插卡＋带 SIM 卡槽的 USB 转接板） | 100 多元 |
| 部署难度 | 较低：改一项模块设置，配置里写明串口模式 | 较高：需要 ADB root 权限、三个模块驱动文件、声音路由脚本和播放录音工具 |
| 服务端版本 | 0.2.0 及以上 | 各版本均支持 |
| 已验证范围 | 只有 `EC20CEFAG`（固件 `EC20CEFAGR08A03M4G`）＋中国移动卡 | `Baiwang` 版本，长期使用 |

价格是维护者 2026-12 了解到的大致水平，以实际购买为准。

**DJI 模块的缺陷请务必先了解**：接通约 1 分钟后开始，大约每 80 秒一次，对方有 4–8 秒完全听不到你。你一直能听到对方，通话也不中断，所以自己往往察觉不到。10 分钟的通话大约断 7 次。问题出在模块内部的闭源固件，软件侧已试过多种办法，没有解决。手上已有这块模块、主要用来收短信和验证码的，可以继续用；经常打较长电话的，请选 EC20。

购买 EC20 前请核对型号和固件，其他型号或固件没有验证过，可能不通。详细依据见[硬件说明](docs/hardware.md)。

## 能做什么

- **电话**：拨号、来电接听、挂断，以及通过 CallKit 显示系统来电界面；App／服务端0.1.1支持接通前模块音频，维护者已确认本轮开发包真机验证通过。使用 DJI 模块时，通话超过约 1 分钟后对方会周期性漏听，见[先选硬件](#先选硬件)。
- **短信**：查看、发送短信，支持确认后删除整个会话或单条历史短信；删除影响共享服务的所有客户端。
- **自定义接入**：填写自己的 HTTPS 服务地址和独立 App Key；主动断开保留最近配置，点击连接即可恢复。设置按连接配置与电话授权、当前状态、历史状态排列。
- **网页验证**：先验证电话与部署是否可用，再使用 App；网页也提供 App Key 管理入口。
- **通话诊断**：自动采集发送、接收异常时间线和数值音量，便于事后排查；不代表已修复断音，真实听感继续验证。
- **部署与推送**：提供 Unraid 部署适配、驱动来源说明和受控 APNs 中继；NAS管理员申请、官方App验证确认后自动取得推送授权。

需要兼容模块、SIM 卡、Unraid 及可用的 HTTPS 服务；本项目不提供号码、套餐或公共电话托管。运营商费用由用户自行承担，支持环境见[硬件说明](docs/hardware.md)。

## 项目组成

| 部分 | 职责 | 在本仓库中的位置 |
|---|---|---|
| [HiDeck](https://github.com/yibaiba/hideck) | 上游设备管理、短信及 AT 指令队列 | 外部依赖，**必须固定 2.1.23**，见下方说明 |
| Unraid 部署与驱动适配 | 容器、宿主服务、声卡及模块音频运行时 | [deploy/unraid](deploy/unraid/README.md) |
| 电话/API 服务与测试网页 | App Key、电话控制、音频、短信代理、推送适配；网页验证部署 | [server](server/README.md)，网页源码在 server/web |
| 随行号 iOS App | 用户手工配置服务，完成日常电话和短信操作 | [ios](ios/README.md) |

网页和 App 共用一套服务、一个模块和一路通话。多把 App Key 代表多个授权客户端，不代表可以同时拨打多路电话。

## HiDeck 必须固定 2.1.23，不要跟随上游升级

随行号服务端只在 **HiDeck 2.1.23** 上验证过。上游更新很快（2026-12 已到 2.1.4x），新版本未经本项目兼容验证，**不能用**。

| 项目 | 固定值 |
|---|---|
| 版本 | 2.1.23 |
| 源码提交 | `97bce3222f8124c3478b7003b69d29e24aede8c0` |
| 镜像 | `yibaiba/hideck:2.1.23` |
| 镜像校验值（digest） | `sha256:b46adb1b8679cbc884838c99291c679b879c8e3b0dc2e793f4bf1a70f2295663` |

- 镜像写 `yibaiba/hideck:2.1.23`，**不要写 `latest` 或 `2.1`**。这两个标签会跟着上游移动：容器一旦被更新或重建，就会悄悄换成新版本。
- Unraid Docker 页面提示 HiDeck 有更新时，**不要点"更新"**，也不要给 HiDeck 开启任何自动更新插件。
- 原因：服务端用 HiDeck 配置里的 HMAC 设置签发短期后台凭据，短信等接口按 2.1.23 的返回格式透传和解析。上游改动其中任何一项，短信、电话控制或 App 登录都可能失效，而且不会有明显报错。
- 核对方法：`docker inspect hideck --format '{{index .Config.Labels "org.opencontainers.image.version"}} {{.Config.Image}}'` 应输出 `2.1.23 yibaiba/hideck:2.1.23`。`docker image inspect yibaiba/hideck:2.1.23 --format '{{.RepoDigests}}'` 应包含上表的校验值。
- 已经用 `latest` 装好的部署：先按上面的方法核对，如果实际仍是 2.1.23，在电话空闲时把模板或 Compose 的镜像改成 `yibaiba/hideck:2.1.23` 再重建即可，镜像相同，不需要重新下载。如果已经变成其他版本，回到 2.1.23 后再核对短信和电话。
- 将来本项目验证了新的 HiDeck 版本，会在这里和 [硬件与依赖](docs/hardware.md) 同时更新固定值；在此之前请保持 2.1.23。

## 开始使用

需要准备：一块模块和能打电话的 SIM 卡、一台能插 USB 的 NAS（**只验证过 Unraid 7.3.4／7.4.1，x86_64**；其他系统没有验证过）、一个能从外网访问的 HTTPS 域名、一部 iPhone 或 iPad。

### 让 AI 帮你部署（推荐）

[部署手册](deploy/unraid/README.md)是写给 AI 执行的：先检测你的 NAS 和模块，再一步步安装、核对、验收。把下面这段话发给能操作你 NAS 的 AI（如 Claude Code、Codex）：

```text
请帮我在 NAS 上部署“随行号”。先完整阅读这份部署手册，再严格按它执行：
https://github.com/callmepopo/Suixinghao/blob/main/deploy/unraid/README.md
我的 NAS：<型号和系统版本>
我的模块：<移远 EC20 / DJI QDC507>
我的域名和反代：<例如 voice.example.org，Nginx Proxy Manager>
NAS 所在地区：<例如中国大陆>；可用代理：<地址，没有就写无>
要求：先做只读检测并告诉我结论；向模块写入设置、改动我已有的配置、重启、打电话或发短信之前先问我；
不要在对话里显示密码、App Key、手机号和 IMEI；没有验证过的项目如实写“未验证”。
```

需要你本人完成的只有几件事：签发 App Key 并填进 App、在 App 里确认开通推送、打一通电话听声音。

### 关于锁屏推送和中继

锁屏来电和短信提醒要经过官方推送中继，它只转发“有来电／有短信”的通知，不经过通话声音和短信内容。中继服务器在美国，并经 Cloudflare 保护，**从中国大陆的 NAS 直接访问可能超时，导致漏掉锁屏提醒**。遇到这种情况，需要让 NAS 通过代理访问中继（建议用美国节点），只在手机上开代理没有用。检测和设置方法见[部署手册第 6 节](deploy/unraid/README.md#6-锁屏推送和中继)。App 打开时的电话和短信直接连你的 NAS，不受影响。

### 自己动手

同样按[部署手册](deploy/unraid/README.md)执行，部署前先读[硬件与依赖](docs/hardware.md)和[第三方声明](THIRD_PARTY_NOTICES.md)。本仓库不分发固件或驱动二进制，自行签名 App 的参考 [iOS 构建说明](ios/README.md)。只检查源码、预览页面不需要硬件，参见[服务端说明](server/README.md)。

## 仓库目录

```text
server/          电话与 API 服务，web/ 为测试网页
deploy/          部署材料：unraid/ 为宿主适配，relay/ 为推送中继
ios/             原生随行号 iOS App 与构建脚本
docs/            架构、硬件、接口、隐私、运行及发布说明
licenses/        自有服务依赖的许可证文本
Version.xcconfig App版本配置（服务端独立在server/Version.xcconfig）
```

HiDeck 是独立上游依赖，不包含其源码；部署者从原项目获取。日常在 develop 开发，main 维护公开版本；本地签名、测试包、服务配置及真实数据不上传。发布流程见[开发与发布说明](docs/releasing.md)。

## 接口与隐私

- [API 规范](docs/API.md)：鉴权、电话状态、事件、音频、短信与错误码。
- [技术支持 / Support](docs/support.md)：求助入口、常见问题与免费使用说明。
- [隐私说明](docs/privacy.md)：本机保存、服务器处理、录音、推送与数据清除边界。
- [运行与回退](docs/operations.md)、[需求与验收](docs/requirements.md)、[已知限制](docs/limitations.md)。

App 不内置个人服务地址或 Key，Key 保存在本机钥匙串；服务端只持久化 App Key 摘要。录音是服务器侧功能，启用前应告知通信参与者；新部署示例关闭录音，既有服务逻辑仍须按文档核对默认行为。

## 官方 App 与源码版本

新 App 身份为 **Suixinghao / com.junpo.suixinghao**，显示名称为“随行号”。它按新 App 安装，需重新配置服务；旧 App 的本机数据不会自动迁移。

支持 iPad 的 App 0.2.2/build81 已正式上架（2026-12-06 核对），取代 0.1.14/build71。2026-12-15 新增台湾区，完整分发范围见 [App Store 上架说明](docs/app-store.md)。官方App的锁屏推送由发布者维护Apple身份，用户无需Apple开发者账号或VPS。当前提供受控自动绑定及原手工方式，前提、部署与验收见[自动开通说明](docs/automatic-push.md)和[中继契约](docs/push-relay.md)。

正式版本将对应固定源码标签、提交、构建环境和产物证明。App 关于页显示源码身份；未提交或有修改的本地构建会明确标记。详见 [发布与源码追溯](docs/releasing.md)。

## 贡献者与致谢

- **[callmepopo](https://github.com/callmepopo)**：项目发起与维护，负责产品需求、方案决策、设备及运行环境、真机验收和发布。
- **[OpenAI Codex](https://github.com/oai-codex)**：主要 AI 开发贡献者，参与服务端与 iOS 客户端开发、问题排查与修复、测试验证、部署适配及文档维护。
- **Claude Code**：AI 开发协作者，参与功能开发、通话音频优化与问题修复。

以上记录项目实际协作角色；GitHub 自动生成的 Contributors 列表按提交署名统计，不能完整反映历史工作量。后续共同作者署名规范见 [贡献说明](CONTRIBUTING.md#提交署名)。

## 许可与协作

本仓库自有代码采用 [MIT](LICENSE)。**HiDeck 的 PolyForm Noncommercial 许可和第三方驱动许可独立适用；MIT 不代表整套依赖允许商用。** 本项目不是移远、DJI、HiDeck、MaVo 或 Unraid 的官方产品。

贡献方式见 [CONTRIBUTING](CONTRIBUTING.md)，安全反馈见 [SECURITY](SECURITY.md)，变更见 [CHANGELOG](CHANGELOG.md)。提交问题时仅使用合成数据，删除号码、短信、设备标识和凭据。


官方推送自动开通由App0.1.9／服务0.1.5起提供：用户自行部署兼容NAS及HTTPS入口，服务0.1.14起默认使用 `sxhpush.jphr.cc`，在NAS管理页申请、App设置页确认，服务器自动领取／续期，无需用户VPS或开发者账号。已注册的中继域名继续可用，已有配置优先。发布者必须启用App Attest核验；旧手工凭据仍兼容。签发台账、身份数据和验证层级见[推送中继](docs/push-relay.md)。维护者及首个网友自建NAS自动绑定均已取得授权记录；真实锁屏送达仍按每套环境独立验收。
