# 随行号 · Suixinghao

**SIM 卡留在家里，用 iPhone 接打这个号码的电话、收发短信。**

随行号由两部分组成：装在你自家 NAS 上的**服务端**，和从 App Store 免费下载的 **iOS App**。服务端通过一块约 50 元的 4G 模块使用你的 SIM 卡，App 随时随地连回家里。通话声音和短信内容只在手机和你的 NAS 之间传输。

*Suixinghao is a self-hosted phone gateway: plug a 4G module with your SIM into a home NAS, then make and receive calls and SMS from the native iOS app. Documentation is in Chinese; see [Support](docs/support.md) for help in English.*

[![Verify public source](https://github.com/callmepopo/Suixinghao/actions/workflows/verify.yml/badge.svg?branch=main)](https://github.com/callmepopo/Suixinghao/actions/workflows/verify.yml)

**[App Store 下载](https://apps.apple.com/us/app/id6820851330)** · **[服务端下载](https://github.com/callmepopo/Suixinghao/releases)** · **[部署手册](deploy/unraid/README.md)** · **[问题反馈](https://github.com/callmepopo/Suixinghao/issues/new/choose)**

<p align="center">
  <img src="docs/images/app-dial.png" width="240" alt="拨号页：输入数字匹配联系人，可选择用手机自己的卡或随行号拨出">
  <img src="docs/images/app-incoming.png" width="240" alt="来电页：显示联系人姓名，可接听或拒接">
  <img src="docs/images/app-sms-code.png" width="240" alt="短信页：自动识别验证码，一键复制">
</p>

<p align="center"><sub>截图来自模拟器，号码、联系人和短信均为虚拟数据。</sub></p>

## 工作原理

```mermaid
flowchart LR
  subgraph HOME["你家里"]
    SIM["SIM 卡 + 4G 模块"] --- NAS["NAS<br/>随行号服务端 + HiDeck"]
  end
  NAS <-->|"HTTPS：通话声音、短信"| APP["iPhone / iPad<br/>随行号 App"]
  NAS -.->|"只通知：有来电、有短信"| RELAY["官方推送中继"]
  RELAY -.-> APNS["Apple 推送"]
  APNS -.->|"锁屏提醒"| APP
```

| 组成 | 负责什么 | 由谁提供 |
|---|---|---|
| 服务端 | 控制模块打电话、收发短信、传声音；签发 App Key；自带测试网页 | 本仓库，装在你的 NAS 上 |
| [HiDeck](https://github.com/yibaiba/hideck) | 识别和管理 4G 模块、保存短信 | 第三方项目，装在同一台 NAS 上 |
| iOS App | 日常打电话、收发短信；填你的服务地址和 App Key 即可使用 | App Store，源码在本仓库 |
| 推送中继 | App 不在前台时，通知手机“有来电／有短信”；不经过通话声音和短信内容 | 维护者免费运行 |

## 功能

- **电话**：拨打、接听、按键输入、静音，听筒／扬声器／蓝牙切换；锁屏时显示系统来电界面；Wi‑Fi 和蜂窝切换时自动重连。
- **短信**：收发、删除、未读角标；验证码直接显示在通知里，点一下复制。
- **联系人与记录**：在手机本地匹配联系人姓名，保留通话记录和未接来电提醒。
- **多设备**：支持 iPhone 和 iPad，每台设备用独立的 App Key，可随时撤销。同一时间只能打一通电话。
- **状态查看**：信号质量、当前频段、连接历史；更换 SIM 卡后自动恢复。
- **通话录音（可选）**：录音只存在你的 NAS，按部署手册安装时默认关闭。开启前请先征得通话对方同意。

## 开始前准备

| 需要 | 说明 |
|---|---|
| NAS | 只验证过 **Unraid 7.3.4 和 7.4.1（x86_64）**。其他 x86_64 Linux NAS 没有验证过；没有 ARM 版本 |
| 4G 模块 | 移远 EC20 或 DJI 第一代 4G 模块，任选一块，见[选择模块](#选择模块) |
| SIM 卡 | 能正常打电话。EC20 只验证过中国移动卡。通话和短信费用由运营商收取 |
| HTTPS 域名 | 手机在外面也能访问到你的 NAS，证书有效 |
| iPhone 或 iPad | **iOS／iPadOS 18 及以上** |
| App Store 账号 | App 目前在美国、中国香港、中国台湾、印度、土耳其、菲律宾上架，**没有在中国大陆上架**，需要用上述地区的账号下载 |

### 选择模块

两种模块用同一个 App 和同一个服务端，区别在部署步骤和通话效果。

| | 移远 EC20（推荐） | DJI 第一代 4G 模块 QDC507 |
|---|---|---|
| 长时间通话 | 实测没有周期断声 | **约每 80 秒，对方有 4–8 秒听不到你** |
| 短信、验证码、1 分钟内的通话 | 正常 | 正常 |
| 大致价格（2026-12） | 约 50 元（插卡＋USB 转接板） | 100 多元 |
| 部署难度 | 较低 | 较高，需要 ADB root 权限和额外驱动 |
| 验证过的型号 | `EC20CEFAG`，固件 `EC20CEFAGR08A03M4G` | `Baiwang` 版本 |

DJI 模块的断声来自模块内部的闭源固件，本项目修不了，而且你自己往往察觉不到。已经有这块模块、主要用来收短信的可以继续用；新买请选 EC20，并核对型号和固件。详见[硬件说明](docs/hardware.md)。

## 快速开始

### 1. 让 AI 部署服务端

[部署手册](deploy/unraid/README.md)是写给 AI 执行的，每一步都有命令、预期结果和出错时的处理。把下面这段话填好，发给能操作你 NAS 的 AI（如 Claude Code、Codex）：

```text
请帮我在 NAS 上部署“随行号”服务端。

1. 先下载整个仓库，不要只读单个网页，手册会引用仓库里的其他文档：
   git clone https://github.com/callmepopo/Suixinghao.git
   没有 git 就下载 https://github.com/callmepopo/Suixinghao/archive/refs/heads/main.zip
2. 完整阅读 deploy/unraid/README.md，再严格按它执行。仓库根目录的 AGENTS.md 是给项目维护者的，不适用于部署。

我的 NAS：<型号和系统版本，以及你怎么连接它，例如 SSH>
我的模块：<移远 EC20 / DJI QDC507>
我的域名和反代：<例如 voice.example.org，Nginx Proxy Manager>
NAS 所在地区：<例如中国大陆>；可用代理：<地址，没有就写无>

要求：先做只读检测并告诉我结论；向模块写入设置、改动我已有的配置、重启、打电话或发短信之前先问我；
不要在对话里显示密码、App Key、手机号和 IMEI；没有验证过的项目如实写“未验证”。
```

也可以自己动手，步骤相同。

### 2. 连接 App

1. 用浏览器打开 `https://你的域名/voice-test/app-access/`，登录后签发一把 App Key。
2. 在 App 的设置里填服务地址 `https://你的域名` 和 App Key，点“连接并验证”。

### 3. 开通锁屏提醒

在同一个网页点“申请开通推送”，10 分钟内到 App 的“设置 → 锁屏推送”确认。不需要 Apple 开发者账号，步骤见[开通锁屏推送](docs/automatic-push.md)。

> **NAS 在中国大陆的请注意**：推送中继在美国，经 Cloudflare 接入，直接访问可能超时，导致漏掉锁屏提醒。这时要让 **NAS** 通过代理访问中继，只在手机上开代理没有用，见[部署手册第 6 节](deploy/unraid/README.md#6-锁屏推送和中继)。App 打开时的电话和短信不受影响。

## 版本

| | 当前版本 | 说明 |
|---|---|---|
| App | 0.2.3 | 需要服务端 0.1.14 及以上，建议用最新版 |
| 服务端 | 0.2.0 | 正式版和测试版 App 通用；使用 EC20 必须 0.2.0 及以上 |
| HiDeck | **固定 2.1.24** | 不要换成其他版本，也不要用 `latest`，否则短信和电话可能失效；还在用 2.1.23 的请升级，见[原因、核对和升级方法](docs/hardware.md#hideck-固定版本) |

服务端发布页标着 Pre-release，是因为 GitHub 的 Latest 标记留给了 App，可以正常使用。升级步骤见[升级与回退](docs/operations.md#升级与回退)，历次变化见[变更记录](CHANGELOG.md)。

## 已知限制

- 音质是普通电话水平；一份服务只能用一块模块、同时打一通电话。
- EC20 只验证过一个型号和中国移动卡。
- 锁屏接听后，在系统通话界面切到免提会自动退回听筒；用车机蓝牙接听时，声音可能留在手机上。

完整清单见[已知限制](docs/limitations.md)。

## 隐私与安全

- App 不内置任何服务地址或账号，App Key 只保存在本机钥匙串，服务端只保存它的摘要。
- 通讯录只在手机本地匹配姓名，不上传。
- 不要把 NAS 管理页、HiDeck 的 7577 端口或服务端的 7581 端口直接开放到公网。

详见[数据与隐私说明](docs/privacy.md)、[隐私政策](docs/privacy-policy.md)和[安全反馈](SECURITY.md)。

## 文档

| 使用和部署 | 开发和维护 |
|---|---|
| [部署手册](deploy/unraid/README.md) | [架构](docs/architecture.md) |
| [硬件与依赖](docs/hardware.md) | [服务接口](docs/API.md) |
| [开通锁屏推送](docs/automatic-push.md) | [服务端说明](server/README.md) |
| [运行、升级与故障判断](docs/operations.md) | [iOS 客户端说明](ios/README.md) |
| [已知限制](docs/limitations.md) | [需求与验收](docs/requirements.md) |
| [技术支持 / Support](docs/support.md) | [发布流程](docs/releasing.md)、[推送中继](docs/push-relay.md)、[App Store 上架](docs/app-store.md) |

```text
server/    服务端（Go），web/ 是内嵌的测试网页
ios/       iOS App（SwiftUI）和构建脚本
deploy/    部署材料：unraid/ 给用户，relay/ 给推送中继
docs/      文档
```

## 参与贡献

欢迎提交[问题和建议](https://github.com/callmepopo/Suixinghao/issues/new/choose)，尤其是其他 NAS、模块型号和运营商的实测结果。提交代码前请看[贡献说明](CONTRIBUTING.md)。Issue 是公开的，请先删掉号码、短信、地址、App Key 和设备标识。

## 致谢

- **[callmepopo](https://github.com/callmepopo)**：发起和维护项目，负责需求、方案决策、真机验收和发布。
- **[OpenAI Codex](https://github.com/oai-codex)**：主要 AI 开发贡献者，参与服务端、iOS 客户端、测试和文档。
- **Claude Code**：AI 开发协作者，参与功能开发、通话音频优化和问题修复。

本项目依赖 [HiDeck](https://github.com/yibaiba/hideck) 管理模块；DJI 模块的语音驱动来自 [MaVo](https://github.com/moluncn/mavo)。

## 许可

本仓库的自有代码采用 [MIT](LICENSE) 许可。**HiDeck 采用 PolyForm Noncommercial 许可，只允许非商业用途**，MIT 不代表整套系统可以商用。其他第三方组件见[第三方声明](THIRD_PARTY_NOTICES.md)。

本项目与移远、DJI、Apple、Unraid、HiDeck 和 MaVo 没有隶属关系。
