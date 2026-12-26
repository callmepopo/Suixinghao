# 硬件支持与第三方依赖

本页说明支持哪些硬件和系统、各自验证到什么程度，以及第三方依赖从哪里取得。安装步骤见[部署手册](../deploy/unraid/README.md)。

## 选哪种模块

支持两种模块，任选一种，插一块就够。**推荐移远 EC20，DJI QDC507 作备选**；对比表见[首页](../README.md#选择模块)。

- **要打较长的电话**：选 EC20。QDC507 约每 80 秒会让对方 4–8 秒听不到你，修不了。
- **只收短信、验证码，或只打 1 分钟内的电话**：两种都可以。已有 QDC507 的不必更换。
- **新购**：选 EC20，价格更低，部署也更简单。请核对型号和固件，见下表。

## 支持矩阵

### 公共部分

| 层 | 要求 | 状态 |
|---|---|---|
| 宿主（当前） | Unraid **7.3.4**（内核 `6.18.58-Unraid`）、**7.4.1**（内核 `6.18.64-Unraid`），Linux amd64 | 已验证：系统自带 option／usb_wwan／usbserial 与 snd-usb-audio，模块开机自动出现四个串口。QDC507 在 7.3.4 上通过双向通话验收及 30 天 SIM 稳定观察，7.4.1 自 2026-12-03 起日常使用；EC20 只在 7.4.1 上验证过 |
| 宿主（历史） | Unraid 6.12 系列，内核 `6.1.126-Unraid` | 只用于 QDC507：依赖 ich777 串口及声卡驱动插件和 `bind-dji-at.sh`；不再作为主线验证 |
| 串口 | option、usb_wwan、usbserial，HiDeck AT 队列 | 禁止两个工具同时占用 AT |
| 通话 | 一份服务一块模块、一通电话、一路声音 | 8 kHz S16_LE 单声道 |
| 运营商 | 国内 SIM | EC20 只用过中国移动卡。用户需自行验证当地 SIM／VoLTE／接续，格式校验不是可接通证明 |
| 其他模块 / 其他 Unraid 版本 / Linux 平台 | 未建立兼容清单 | 不支持一键安装或通用驱动承诺；Unraid 7.x 其他小版本大概率可用，但未逐一验证 |

### 两种模块

| | A. 移远 EC20（推荐） | B. DJI 第一代 4G 模块 QDC507（备选） |
|---|---|---|
| 已验证型号 | `EC20CEFAG`，固件 `EC20CEFAGR08A03M4G` | USB product `Baiwang`，模块内核 `3.18.44` |
| USB 身份 | `2c7c:0125`，USB product `Android` | `2ca3:4006`，或已转换的 `2c7c:0125`，先读回 |
| 服务端 | 0.2.0 及以上，`VOICE_WEB_AUDIO_MODE=serial` | 各版本，默认的 `alsa` |
| 声音通道 | 模块的 USB 串口（NMEA 口），不用声卡和 ADB | 宿主 USB Audio／ALSA，加模块内临时驱动 |
| 额外依赖 | 无 | `aplay`／`arecord`、ADB、模块语音资源、已授权的 root USB ADB 和 UAC；路由脚本严格核对，不自动开放 ADB 或改配置 |
| 换 USB 口 | 自动识别（0.2.0 起） | 自动识别（按 ADB serial） |
| 已知问题 | 未发现周期断声；验证范围有限 | **周期断声，修不了**，见[已知问题](#已知问题通话中对方周期性听不到你) |

## EC20 串口语音：依据与细节

只在 `EC20CEFAG`（固件 `EC20CEFAGR08A03M4G`）＋ HiDeck 2.1.23、2.1.24 上验证过，其他型号、固件或 HiDeck 版本未验证，可能不通。下面的通话数据都测自 2.1.23。维护者 2026-12-22 起把主号放在这块模块上日常使用。

2026-12-22 用 EC20 拨打 iPhone 实体卡两通，由服务端测试程序代替 App 收发声音：

| 通话 | 方向 | 结果 |
|---|---|---|
| 16 分钟 | 对方说，EC20 收 | 第 256.7、576.7、896.7 秒都没有断声；对方手机放稳时漏听 0.47% |
| 16 分钟 | EC20 说，对方听 | 对方耳听没有断声，没有录音数据 |
| 5 分半 | EC20 说，对方听 | 对方手机录音对比原音，漏听 0.00%；期间模块最长 0.32 秒不收声音，对方没有受影响 |

要点：

- **USB 声卡（`AT+QPCMV=1,2`）同样断声**，开局决定两种表现之一：接通后第 256.7 秒起双向停约 17 秒、此后每 320 秒一次；或与 QDC507 相同的约每 80 秒断 7–8 秒。通话中重开宿主声音流躲不过。
- **串口语音（先 `AT+QPCMV=0` 再 `AT+QPCMV=1,0`）实测没有上述断声**：声音走模块 NMEA 串口（USB 接口 1），8 kHz 16 位单声道，双向同一串口；宿主按模块送来的量回写，送声节拍跟着模块走。测试通话 5–15 分钟，上行漏听 0.00%–0.13%、下行约 0.5%。该设置断电不保存，GNSS 须关闭。
- 服务端 0.2.0 起可设 `VOICE_WEB_AUDIO_MODE=serial` 走这条通道：每通电话拨号／接听前设置 `QPCMV`（刚挂断时模块拒绝切换），整通电话保持串口打开。HiDeck 每次连上模块都会把它设回声卡（1,2），而且把 `+QPCMV` 查询结果当主动上报吞掉，所以经 HiDeck 读不到当前设置；服务以模块对切换指令回 OK 为准。测试程序的 1000 秒通话、EC20 拨出和通话中重连已通过，来电锁屏接听已在 iPhone 上确认；**尚未验证**：15 分钟以上的 App 真实通话。
- EC20 拨出时，模块常常每约 0.25 秒有 0.17–0.4 秒不收主机写入的上行声音（下行照常逐帧到），原因未明。串口写入若和收手机声音同步进行，手机的声音会跟着停、卡完一次要十几帧，来不及就补静音（一通 App 实测约一半上行成了静音）。0.2.0 起补帧前先等手机的声音最多 20 ms，串口写入走独立队列（最多 1 秒）。模块偶尔也会成批送声（见于通话开始）：两次到货间隔超过 0.1 秒就改为每 20 ms 匀速回写（最多领先模块 0.32 秒）并匀速转给手机，10 秒内不再出现即恢复逐帧。挂断日志记成批次数、最长间隔、等帧数、写入卡顿次数和最长卡顿。
- 出现写入卡顿的通话里（多见于拨出，接听也遇到过），模块送来的声音还会整通错开一个字节，直接播放就是大噪音。build29 起服务按声音内容识别并自动对齐，挂断日志的“对齐”大于 0 即表示这通遇到过。
- 接入 HiDeck：EC20 出厂把新短信等主动上报送到 `uart1`，HiDeck 在 USB AT 口收不到，需 `AT+QURCCFG="urcport","usbat"`（会保存）；不要打开 HiDeck 的“电话”开关（见[部署说明](../deploy/unraid/README.md#a-移远-ec20推荐)）。
- 声音口自动识别（0.2.0 起）：`VOICE_WEB_SERIAL_INTERFACE` 不填时，每通电话查找宿主上唯一一台 `2c7c:0125` 且不是 QDC507（USB product `Baiwang`）的模块，用它的 USB 接口 1。换 USB 口不用改配置。同时插着两台以上符合条件的模块时不猜，需手工指定。
- 维护者的模块打开了 USB 声卡功能（`AT+QCFG="usbcfg"` 末位为 1）。串口语音不使用声卡，但该功能关闭时没有验证过。

## 已知问题：通话中对方周期性听不到你

用 QDC507 模块通话时，对方会周期性听不到你这边的声音。这是这块模块自身的缺陷，也是推荐 EC20 的主要原因，部署前请先了解。

- **现象**：接通约 1 分钟后（实测首次在第 58–65 秒）开始，大约每 80 秒一次，对方有 4–8 秒完全听不到你；你这边始终能听到对方。通话不会中断，断声过后自动恢复。
- **影响**：10 分钟的通话大约断 7 次，对方合计漏听约 5%–10%。只影响你说给对方听的方向（上行）；短信收发、验证码、来电提醒、接听和挂断不受影响，1 分钟以内的短通话一般碰不到。
- **原因**：问题出在模块内部的语音处理（DSP，闭源固件）。本项目的服务端、App、手机网络（Wi‑Fi／蜂窝）和宿主 USB 声音都已排除：断声时刻固定，绕过 App 直接由服务端送测试音频、换网络都照样出现；通话中重开宿主声音流也不会改变断声时刻。具体机制尚未确认。
- **已尝试、未解决**：服务端缓冲与送声节拍调整；通话中重开宿主声音流；换用模块内另一条语音输入通路（有时不再周期断声，但约 4 分钟后对方完全听不到并被网络挂断，更不可用，未采用）。
- **上游**：已在 [MaVo #4](https://github.com/moluncn/mavo/issues/4)、[HiDeck #110](https://github.com/yibaiba/hideck/issues/110) 反馈；HiDeck 作者确认使用同一批模块语音资源时同样出现，目前没有修复。
- **建议**：只用来收发短信、接验证码和打 1 分钟内的短电话；需要长时间通话请改用移远 EC20，实测没有这个问题。

## HiDeck 固定版本

随行号固定搭配 **HiDeck 2.1.24**。上游更新很快，更新的版本没有经过本项目验证，**不要用**。

| 项目 | 固定值 |
|---|---|
| 镜像 | `yibaiba/hideck:2.1.24` |
| 镜像校验值（digest） | `sha256:7ef08dcfd82d73c263eda30d2bb6f0b9d9748ec08ffb61105631fd01f39806bb` |
| 源码提交 | [`b6bc180e1d15f7a9f2e3cde5beb920c4911b5a19`](https://github.com/yibaiba/hideck/tree/b6bc180e1d15f7a9f2e3cde5beb920c4911b5a19)。镜像标签里写的是 `3fd3d6a`，标错了：镜像里的程序与上游 v2.1.24 发布页的程序校验值一致 |

- **原因**：服务端用 HiDeck 配置里的 HMAC 设置签发短期后台凭据，短信等接口按固定版本的返回格式解析。上游改动其中任何一项，短信、电话控制或 App 登录都可能失效，而且不会有明显报错。
- **镜像写完整版本号**，不要写 `latest` 或 `2.1`。这两个标签会跟着上游移动，容器一旦更新或重建，就会悄悄换成新版本。
- **不要点更新**：Unraid 的 Docker 页面提示 HiDeck 有更新时不要点，也不要给它开启自动更新插件。
- **核对方法**：第一条命令应输出 `2.1.24 yibaiba/hideck:2.1.24`，第二条应包含上表的校验值。

  ```sh
  docker inspect hideck --format '{{index .Config.Labels "org.opencontainers.image.version"}} {{.Config.Image}}'
  docker image inspect yibaiba/hideck:2.1.24 --format '{{.RepoDigests}}'
  ```

- **还在用 2.1.23 的，请升级**：2.1.23 把超过 6 位、不带 `+` 的号码都当成国际号码，发往 `106` 平台号的短信（例如注册时要求发短信验证）显示发送成功，平台却收不到。App 和服务端不用跟着更新。
- **怎么换到 2.1.24**：先备份 HiDeck 的 `config` 和 `data` 目录，在电话空闲时把模板或 Compose 里的镜像改成上表的值，再重建容器。电话和短信会中断十几秒。之后各收发一条短信、拨打和接听各一次，确认正常；短信能发不能收的，见[故障判断](operations.md#故障判断)。
- **用 `latest` 装的**：先按上面的方法核对实际版本，不是 2.1.24 的，同样换成 2.1.24。比 2.1.24 新的版本换回来没有验证过，务必先备份。

## 依赖与取得方式

| 依赖 | 原来源 | 许可边界 | 本仓库处理 |
|---|---|---|---|
| HiDeck **2.1.24（必须固定）** | [yibaiba/hideck](https://github.com/yibaiba/hideck) | PolyForm Noncommercial 1.0.0，只允许非商业用途 | 只引用，不打包源码和镜像；固定值与核对方法见[上一节](#hideck-固定版本) |
| 宿主串口驱动 | Unraid 7.x 内核自带 option／usb_wwan；6.12 历史基线用 [ich777 Unraid 驱动构建项目](https://github.com/ich777/unraid_kernel) | Linux 驱动遵循对应许可 | 7.x 无需安装；6.12 不分发，按实际内核向原提供者获取 |
| 宿主声音驱动 | Unraid 7.x 内核自带 snd-usb-audio；6.12 历史基线用 [ich777 Sound Driver](https://github.com/ich777/unraid-sound-driver) | 以 Linux 模块及插件许可为准 | 7.x 无需安装；6.12 用户安装原插件，核对内核 |
| `aplay`／`arecord` | [alsa-utils](https://github.com/alsa-project/alsa-utils) | GPL-2.0 | Unraid 7.x 自带 libasound 但不带这两个程序；用户自行取得与系统 glibc 兼容的 alsa-utils，不由本仓库分发 |
| 模块语音资源 | [MaVo v0.1.2](https://github.com/moluncn/mavo/releases/tag/v0.1.2) | 用户态 bridge MIT；两个内核模块 GPL-2.0 | 只说明提取位置与 SHA-256，不分发二进制 |
| 模块内核来源 | [quectel_eg25_kernel](https://github.com/the-modem-distro/quectel_eg25_kernel/tree/82ed00908b3e8efc3ff0de27d2b5a7c0524ecd7f) | GPL-2.0 | 引用来源；不是标准 EG25 固件烧录步骤 |
| ADB | [Android SDK Platform Tools](https://developer.android.com/tools/releases/platform-tools) | 原下载条款 | 安装适合 Linux amd64 的原工具，不上传工具包 |
| ALSA | [ALSA 项目](https://www.alsa-project.org/) | 工具与库各自许可 | 使用宿主的 arecord/aplay，保留依赖说明 |

第三方许可主清单见根 [THIRD_PARTY_NOTICES](../THIRD_PARTY_NOTICES.md)。HiDeck 的非商业限制不会因自有代码使用 MIT 而消失；按上游条款使用，不用“MIT 整套系统”覆盖上游限制。

## QDC507 的驱动获取与校验

本节只用于 DJI QDC507。使用 EC20 不需要这些文件；Unraid 7.x 插上后有四个串口即可。

1. 宿主先只读记录 `cat /etc/unraid-version` 与 `uname -r`。**Unraid 7.x**：插上模块后用 `lsmod` 确认 `option`、`usb_wwan`、`snd_usb_audio` 已由系统加载，`ls /dev/ttyUSB*` 应有四个串口，`cat /proc/asound/cards` 应有 `Baiwang` 声卡；不要安装 ich777 驱动插件，也不需要 `bind-dji-at.sh`（系统 option 驱动直接识别 `2c7c:0125`）。如果 `command -v aplay arecord` 找不到，自行取得 alsa-utils 的 `aplay`（`arecord` 可为指向它的链接），以及缺失时的 `/usr/share/alsa` 配置。把它们保存在启动盘，由 `/boot/config/go` 在启动电话服务**之前**安装到 `/usr/local/bin`；`service.sh` 会自动把该目录加入服务的 PATH。**6.12 历史基线**：确认需要的 `option/usb_wwan` 与 `snd-usb-audio` 是否已具备；从原提供者取得完全同内核包。历史包名称为 `usbserial-20250120-6.1.126-Unraid-1.txz` 与 `sound-20250120-6.1.126-Unraid-1.txz`，包描述均署名 ich777；不把文件名相近或同主版本当兼容证据。
2. 核对原下载提供的校验和，再查看包清单、静态依赖与 `modinfo` 的 vermagic。MD5 仅用于原包完整性核对，不作为安全签名。先备份现有插件/驱动配置，安装动作由维护者明确授权，不自动 `curl | sh`。
3. 从 MaVo v0.1.2 原 Release 下载包，在受信任开发机仅解压，不必启动 macOS App。从 `MaVo.app/Contents/Resources/ModuleVoice/` 取得 `qdc507_aprv3.ko`、`qdc507_voice.ko`、`mavo-pcm-bridge.armv7` 和许可证。复制到宿主自己的 MODULE_ASSETS 目录，保留上游许可。
4. 在 Linux 从资源目录执行 `sha256sum -c /path/to/module-voice.SHA256SUMS`。必须三项全通过；校验文件随本仓库 `deploy/unraid/` 提供。旧随包报告曾描述 `qdc507_afe`，不要用旧名称/旧校验值代替本清单，也不要照旧报告执行硬件命令。
5. 只读核对 USB product、目标 ADB serial（USB 口由路由脚本按 serial 自动查找）、内核 `3.18.44`、root 已获授权、宿主 ALSA 卡与模块 D4 节点。将确认后的目标配置填自己的 service.env。路由入口只向临时目录加载上述固定资源和恢复临时音频路由；不修改 USB/IMS/APN、不启用 ADB、不刷固件。
6. 初次硬件开通与 USB 身份/ADB/UAC配置是独立高风险准备步骤，当前公共仓库不提供自动写入安装器。需要这些变更时，先 inspect/query完整基线、备份，再逐项授权。严禁刷标准 EG25-G 固件。

GPL 二进制如以后由本项目重新发布，必须同时核实并提供其完整对应源码、修改和构建/安装脚本；只有 COPYING 与旧构建报告不足以完成这项工作。首版通过上游引用获取，保持版权和发布责任清楚。
