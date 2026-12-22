# Unraid 部署

这是随行号的通用部署入口，只包含代码、配置示例与第三方获取说明。维护者在 Unraid 7.4.1 上按本目录脚本运行；其他服务器、模块和网络环境须自行验证。

## 部署结果

| 对象 | 用途 | 暴露范围 |
|---|---|---|
| HiDeck 2.1.23 容器（必须固定，不跟随上游） | 模块发现、短信、统一 AT 队列 | 7577 仅可信网络/反代，不直接公网 |
| 随行号宿主服务 | 统一 API、电话控制、PCM 音频、App Key、测试网页 | 默认 127.0.0.1:7581，由 HTTPS 反代提供 `/voice-test/` |
| 网页 | 管理 Key，基础电话测试 | `https://voice.example.org/voice-test/` |
| App | 用户最终入口 | 设置中填 `https://voice.example.org` 和自己的 App Key |

短信测试使用 HiDeck 原网页或 App；本仓库内嵌网页集中于电话和 Key 管理。App Key 不是 Unraid 管理 Key、Apple API Key 或网页密码。接口及响应以 [API](../../docs/API.md) 为准。

## 前提

- 支持矩阵与驱动版本见 [硬件和第三方依赖](../../docs/hardware.md)。已验证宿主为 **Unraid 7.3.4 / 7.4.1**（内核 6.18.x，系统自带串口及 USB 声卡驱动）；Unraid 6.12（内核 `6.1.126-Unraid`）为历史基线。模块为 QDC507/Baiwang、模块内核 `3.18.44`、已授权 root USB ADB/UAC。其他版本、模块和运营商不能直接视为可用。
- 宿主需要 Bash、`flock`、coreutils、ALSA 的 `arecord`/`aplay`、串口/USB 声音驱动、ADB。Unraid 7.x 自带驱动但不带 `aplay`/`arecord`，须按硬件文档自行补齐；6.12 需要与内核匹配的驱动插件。模块语音驱动和 bridge 由用户从原项目获取，本仓库不分发二进制。
- 先确认没有其他工具占用同一 AT 接口及模块音频路由，整个运行期都须独占；已有语音工具由操作者明确停止后再接管，本脚本不替你停止已有业务。路由停止会关闭模块 UAC 并写入共享语音 FIFO，因此不能与其他语音方案同时运行，也不能保证在共享模块上停止本服务对另一方案无影响。不把 USB 身份转换、ADB 授权、USB/IMS/APN 或固件写入夹带在安装步骤中。
- 配置、Key 摘要、推送令牌、短信库、录音均存宿主运行目录，禁止保存到 Git checkout。HiDeck 配置沿用其独立目录；自有数据默认 `/mnt/user/appdata/suixinghao`。

## 步骤

1. 在可信开发机按 [服务 README](../../server/README.md) 构建 Linux amd64 二进制；只用仓库源码和根版本文件。上传你准备发布的版本及摘要到自己的 Unraid，保留旧版本备份。
2. 在 Unraid 创建 HiDeck 的 `config/data/logs` 目录，复制 `examples/hideck.yaml.example` 为运行目录的 `config.yaml`，将占位密码换成私有随机密码。不要直接拿示例密码上线。使用 [DockerMan 模板](dockerman/README.md) 或本目录 `docker-compose.yml` 二选一，**固定 `yibaiba/hideck:2.1.23`，不要改成 `latest`，Unraid 提示更新时也不要点**；原因和核对方法见 [README](../../README.md#hideck-必须固定-2123不要跟随上游升级)。
3. 在 HiDeck 中检查模块在线和短信功能。电话只能复用 HiDeck AT 队列，不同时用额外串口进程。Unraid 7.x 的系统 option 驱动直接识别 `2c7c:0125`，开机即有四个串口，不需要 `bind-dji-at.sh`；该脚本只用于 6.12 历史基线（默认要求内核 `6.1.126-Unraid`）。需要手动补串口绑定时，先检查内核与唯一目标，再设置 `HIDECK_USB_DEVICE` 后执行 `bind-dji-at.sh`；默认 VID/PID 为 `2c7c:0125`，其他身份必须明确设置。该脚本只添加宿主驱动绑定，不转换设备身份。
4. 按硬件文档获取和核验驱动。把三份模块文件放到 `$VOICE_WEB_DATA_DIR/drivers/module-voice/`；ADB 路径和 ADB serial 必须来自本机只读检查（`adb devices`），填入自己的配置，不能复用他人的值。模块所在 USB 口由 `module-route.sh` 每次按 ADB serial 自动查找，并核对 USB 身份与产品名；重启或换插口后无需改配置。
5. 将本目录五个 shell 脚本和 `module-voice.SHA256SUMS`、构建好的 `voice-web` 放到自己的自有数据目录。复制 `examples/service.env.example` 为 `service.env`，填写地址、设备 ID、ALSA 设备与路由目标。复制 `examples/recording.json.example` 为 `recording.json`。目录 `0700`，私有 env、JSON 和密钥 `0600`，二进制及 `module-route.sh` 等脚本 `0700`。复制此示例后本次部署的录音配置为关闭；服务代码在文件缺失/损坏时仍回到开启，不能用删除文件停录音。仅在参与通话者明确同意后开启。
6. 用 `bash /mnt/user/appdata/suixinghao/service.sh start` 启动。默认只绑定回环；检查 `/voice-test/health`，再配置既有 HTTPS 反代、网页认证、Key 签发与撤销。不把无认证的健康成功当作模块/语音验收。需要公网时使用有效证书与可信 DNS，具体基础设施由用户管理。
7. 自有脚本在磁盘数据目录，以 `bash` 运行；在你确认开机恢复行为后，才向 Unraid `/boot/config/go` 添加 `bash /mnt/user/appdata/suixinghao/service.sh start`。不要覆盖已有 go 文件。Unraid 7.x 的驱动由系统自动加载，但 `aplay`/`arecord` 须在 go 中、启动服务之前补齐；6.12 的串口/声音驱动由对应插件随开机恢复。两者都要另做一次重启验收。
8. 在网页 `/voice-test/app-access/` 登录 HiDeck 管理账号，为每台手机签发独立 Key；仅显示一次。App 填 HTTPS 根地址与 Key，不填 `/voice-test/` 子路径。实际拨号、短信发送和硬件写入由操作者明确决定，每次限定目标与次数。

首次部署建议先完成只读状态、网页和 App 演示/前台验证；APNs 与锁屏按 [App Store 后续](../../docs/app-store.md) 单独处理。

## 配置唯一入口

以 `examples/service.env.example` 定义的名字为准，完成值仅维护在宿主 `service.env`。`service.sh` 默认读取 `$VOICE_WEB_DATA_DIR/service.env`；自定义位置用 `VOICE_WEB_ENV_FILE` 指定，启动/停止/状态必须使用同一位置。文件为 shell assignments，脚本会 source，须 root 拥有且不允许普通用户写入。

| 配置 | 默认或示例 | 说明 |
|---|---|---|
| `VOICE_WEB_UPSTREAM` | `http://127.0.0.1:7577` | HiDeck 服务 |
| `VOICE_WEB_CONFIG_FILE` | `/mnt/user/appdata/hideck/config/config.yaml` | 后台短期凭据适配用配置，仅宿主可读 |
| `VOICE_WEB_DEVICE_ID` | `eth1` | HiDeck 实际设备 ID；按发现结果调整 |
| `VOICE_WEB_DATA_DIR` | `/mnt/user/appdata/suixinghao` | 自有运行数据 |
| `VOICE_WEB_RECORDINGS_MAX_GB` | `1` | 可选；通话录音总量上限（GB，1–1000 的整数），超出后删最旧的；写错按 1 处理。每分钟通话约占 4 MB |
| `VOICE_WEB_MODULE_ROUTE` | `$DATA_DIR/module-route.sh` | 服务执行 `start/stop` 的路由入口 |
| `VOICE_WEB_AUDIO_DEVICE` | `hw:CARD=Baiwang,DEV=0` | 宿主 ALSA 设备 |
| `VOICE_WEB_AUDIO_MODE` | `alsa` | 通话声音通道：`alsa`＝模块 USB 声卡（QDC507 用）；`serial`＝模块串口语音（`AT+QPCMV=1,0`，实验，只验证过 `EC20CEFAG`＋固件 `EC20CEFAGR08A03M4G`，见[硬件说明](../../docs/hardware.md#其他模块ec20-串口语音实验)）。`serial` 时不用 ALSA、ADB 与路由脚本 |
| `VOICE_WEB_SERIAL_INTERFACE` | 无（`serial` 时必填） | 模块语音串口所在 USB 接口，如 `1-10:1.1`（插在 1-10 口的 EC20 的 NMEA 口）；每通电话按接口现查串口号，并核对是移远模块 |
| `VOICE_WEB_INSTANCE` | `suixinghao` | 守护进程名，决定 `/var/run/<名>-supervisor.pid/.lock`；同机跑第二份服务时必须不同 |
| `VOICE_WEB_ADDR` | `127.0.0.1:7581` | 服务监听 |
| `VOICE_WEB_ALLOWED_ORIGINS` | `https://voice.example.org` | 浏览器合法来源，多个用逗号分隔 |
| `VOICE_WEB_BINARY` | `$DATA_DIR/voice-web` | 守护启动的二进制 |
| `VOICE_WEB_ADB` | `/usr/bin/adb` | 实际 ADB 路径 |
| `VOICE_WEB_ADB_SERIAL` | 必填，无默认 | USB ADB 目标；不上传值 |
| `VOICE_WEB_MODULE_USB_ID` | `2c7c:0125` | 模块 USB 身份（厂商:产品），未转换的设备须明确改为实际值 |
| `VOICE_WEB_MODULE_USB_DEVICE` | 不再需要 | 旧配置项；USB 口改为自动查找，保留不影响运行，与实际插口不同时只打印提示 |
| `VOICE_WEB_MODULE_ASSETS` | `$DATA_DIR/drivers/module-voice` | 核验后的三个模块资源 |

自有数据文件默认跟随 DATA_DIR，可独立覆盖 `VOICE_WEB_APP_KEYS_FILE`、`VOICE_WEB_RECORDING_FILE`、`VOICE_WEB_CONNECTION_HISTORY_FILE`、`VOICE_WEB_VOIP_TOKENS_FILE`、`VOICE_WEB_SMS_PUSH_TOKENS_FILE`、`VOICE_WEB_SMS_CURSOR_FILE`。APNs 自签构建配置见 `examples/apns-self-build.env.example`，所有私钥示例值为空。

## 一台 HiDeck 管多台模块

一份服务只驱动一台模块。HiDeck 管着多台时，每台各起一份服务：独立的 `VOICE_WEB_DATA_DIR`、`VOICE_WEB_ADDR`、`VOICE_WEB_INSTANCE`，`VOICE_WEB_DEVICE_ID` 填各自的设备 ID，`service.sh` 也从各自目录启动。App 经某份服务看到的设备列表、短信联系人和发短信都只限它那台设备：别的设备的联系人不显示（卡已不在任何设备里的旧短信照常显示），推送也只提醒本设备的新短信。

在 HiDeck 里，交给本服务打电话的模块**不要打开 HiDeck 自己的“电话”开关**：国内卡打开后会被强制走 HiDeck 原生 VoLTE，它依赖 QMI 通道、还会改模块的 IMS／MBN／USB 设置，与本服务冲突。HiDeck 新加设备默认飞行模式，加完要在卡策略里关掉飞行。

新设备的 ID 要按字母顺序排在原设备之后（例如原设备 `eth1`，新设备用 `quectel-ec20` 而不是 `ec20`）：HiDeck 按 ID 排序返回设备列表，0.1.18 之前的服务不按设备过滤，它连着的 App 新建短信默认用列表第一台。

## HTTPS / NPM

`examples/nginx.conf.example` 适用于同宿主 nginx；`examples/npm-location.conf.example` 是 NPM Custom Location `/voice-test/` 的 Advanced 内容。保留完整路径、Bearer/Cookie、WebSocket 升级，关闭 SSE 缓冲，超时足够覆盖通话。NPM 自行生成 Host 与转发协议头，不要在 Advanced 再定义重复头；NPM 的 `$host` 不保留非默认公网端口，使用此类端口时必须在 `VOICE_WEB_ALLOWED_ORIGINS` 配置完整的 HTTPS 来源，并实测网页 Cookie/声音握手。

若 NPM 在独立容器，`127.0.0.1` 指该容器，无法访问宿主回环服务。此时仅在可信内网将服务监听改为宿主可达地址，并用防火墙限制 7581 的调用方为反代；在 NPM UI 填自己的宿主地址与 7581。不要直接暴露 7577、7581 或开放 Unraid 管理面。所有对外 API 统一为 `https://voice.example.org/voice-test/...`。反代访问日志应排除查询字符串中的号码/卡片标识，示例直接关闭这一路径的访问日志。

## 运行与回退

`service.sh status` 查看守护；`stop` 优雅停止并等待最多 90 秒；`start` 启动，服务退出约 5 秒后恢复。不要直接 kill 子进程，否则守护会再次拉起。日志在服务运行间隙超过 5 MiB 时轮转，不是运行中硬上限。

升级前确认电话 idle，备份二进制、脚本和配置；停止 → 替换二进制/脚本 → 启动 → 核对版本、鉴权和 idle。失败按相同顺序恢复旧二进制和脚本，保留 Key、短信、令牌与历史数据，避免整库回退。路由恢复不改变 USB/IMS/APN，不刷机；不匹配内核、无 root ADB 或缺资源时拒绝启动声音。

更完整的日常维护与验收见 [运行说明](../../docs/operations.md) 和 [需求与验收](../../docs/requirements.md)。

## 官方App推送中继

发布者使用独立中继进程和私有Apple凭据；用户电话服务只配置独立后端授权，不持有发布者私钥。部署及验收见 [推送中继](../../docs/push-relay.md)。官方中继已在运行，配置它不改变既有电话服务或硬件状态。

使用官方TestFlight／App Store版本时，服务0.1.14起已内置官方中继地址：新部署不用填写中继URL，也不设置`VOICE_WEB_PUSH_RELAY_KEY_FILE_PRODUCTION`，直接在管理页申请即可；已有手工凭据可以继续用。只有连接自定义中继，或使用0.1.13及更早版本时，才需要在私有`service.env`填写`VOICE_WEB_PUSH_RELAY_URL_PRODUCTION`并重启服务。公开示例中的`relay.example.org`仅用于说明格式，不能连接实际服务。旧版本曾留下的空`endpoint`会在补齐地址并重启后保留原实例身份自动修复。


用户首次开通的前提、步骤与既有手工授权迁移见[自动推送说明](../../docs/automatic-push.md)；不能只安装App就为任意服务器领取授权。

## 服务0.1.14：默认官方中继

**已注册的中继域名继续可用，原凭证与授权不因新域名上线失效。新的默认中继地址是 `sxhpush.jphr.cc`；升级保留已有显式配置及自动授权原地址，不自动迁移。**

新部署默认Production为 `https://sxhpush.jphr.cc/push-relay/v1/push`，Sandbox为 `https://sxhpush.jphr.cc/sandbox/push-relay/v1/push`。不设置手工Key文件即可在NAS管理页申请、官方App确认，由中继自动验证、签发，NAS领取及续期。地址公开不代表已获推送权限。

显式环境配置优先于旧通用配置，其次保留已保存自动授权的原地址，最后才使用内置默认。仅填手工Key而缺URL时拒绝借用默认入口。未申请中继的自签名直接APNs保持原行为。

新旧官方入口共用对应环境授权库，凭证不绑定域名；NAS自动授权会核对保存的endpoint。因此迁移已有自动授权须在确认官方别名等价、电话空闲并备份后，同时调整该环境URL配置与私有relay-auto状态中的endpoint，保留原seed、credential、grant_id及期限，不修改另一环境。不能直接将凭证迁移到其他人的中继。

> **中国大陆网络**：官方中继域名 `sxhpush.jphr.cc` 经 Cloudflare 代理。部分大陆运营商线路可能出现连接超时或不稳定，影响锁屏来电和短信提醒。如果 NAS 已有可用的代理，建议优先将该域名的流量经稳定的美国节点转发。请在 NAS 或其网关上配置分流，只在 iPhone 上开启代理不会影响 NAS 到中继的连接。配置后可从 NAS 多次访问 `https://sxhpush.jphr.cc/push-relay/health` 检查是否稳定返回 HTTP 200，再用一次锁屏来电确认推送。

新入口经Cloudflare代理，使用HTTPS、禁缓存及接口限流，API不能弹浏览器人机验证。旧直连入口保留，不能宣称源站IP完全隐藏。域名及配置验收不替代真实锁屏送达测试。App代码、版本及签名无需改动。
