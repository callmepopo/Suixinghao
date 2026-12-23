# 架构

随行号由用户自建的服务端、iOS App 和发布者运行的推送中继组成。电话控制、短信正文和通话声音只在 App、用户的 NAS 和模块之间传输，不经过中继。

```mermaid
flowchart LR
  A[iOS 随行号] -->|HTTPS / App Key| P[HTTPS 反代]
  W[测试网页 / 管理员] -->|账号密码 / 会话| P
  P --> S[随行号服务 voice-web]
  S -->|HTTP / AT 队列 / 短信| H[HiDeck]
  H --> M[4G 模块 / SIM：EC20 或 QDC507]
  S -->|声音：EC20 走串口，QDC507 走 ALSA 和临时路由| M
  S -->|来电 / 固定短信提醒| R[发布者中继]
  A -.->|经 NAS 提交应用证明与确认| R
  R --> N[Apple APNs]
  N -->|PushKit / CallKit / 通知| A
  S -.->|自行签名时可直连 APNs| N
```

## 组成

| 组成 | 职责 | 位置 |
|---|---|---|
| HiDeck | 模块发现、短信库、统一 AT 队列 | 第三方项目，[固定 2.1.23](hardware.md#hideck-必须固定-2123)，只引用 |
| 服务端 `voice-web` | App Key、电话控制、声音与事件通道、短信代理、诊断、推送 | `server/` |
| 测试网页 | 基础电话测试、App Key 和推送开通管理，内嵌在服务端程序里 | `server/web/` |
| Unraid 适配 | 守护脚本、QDC507 的声音路由、配置示例 | `deploy/unraid/` |
| iOS App | 短信、拨号、系统来电界面、声音和设置 | `ios/` |
| 推送中继 | 固定 topic 的推送、自动开通、授权台账；与服务端是同一程序的 `relay` 模式 | `server/`、`deploy/relay/` |

## 主要设计

- **电话控制和声音分开**：拨号、接听、挂断都经 HiDeck 的统一 AT 队列，避免多个程序抢占 AT 口；声音不经过 HiDeck，EC20 走模块的 USB 串口，QDC507 走宿主 ALSA 和模块内的临时驱动。
- **两种模块共用一套程序**：只有服务端配置不同，App 和接口完全一致。
- **只暴露一个入口**：公网只能访问 HTTPS 的 `/voice-test/` 路径，Unraid 管理接口、HiDeck（7577）和服务端端口（7581）都不对外。
- **凭据互相独立**：网页用 HiDeck 账号密码，App 用独立 App Key，中继用另一套后端凭据，Apple 私钥只在发布者手里。
- **不依赖第三方打包**：第三方驱动和 HiDeck 只引用、不分发，许可见[第三方声明](../THIRD_PARTY_NOTICES.md)。

延伸阅读：[接口](API.md)、[推送中继](push-relay.md)、[数据与隐私](privacy.md)、[发布流程](releasing.md)。
