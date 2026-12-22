# 项目架构与公开边界

一套用户自建服务提供网页与iOS两个入口；电话/API服务承担App核心后端。发布者另运行独立推送中继，用户的电话控制、短信正文和声音不经过该中继。

| 组成 | 职责 | 代码/资料归属 |
|---|---|---|
| HiDeck | 模块发现、短信库、统一AT队列 | 外部项目，固定2.1.23，只引用 |
| Unraid部署与驱动适配 | 宿主串口/声音依赖、开机守护、模块临时路由 | `deploy/unraid/`；第三方驱动引用 |
| 统一服务与测试网页 | App Key、电话控制、SSE/PCM、短信白名单、诊断/推送；网页做基础电话/Key测试 | `server/` 和内嵌 `server/web/` |
| 发布者推送中继 | 固定topic推送、受控自动绑定、实例授权与私有台账 | `server/` 的 relay 模式，部署在发布者VPS |
| 随行号iOS App | 用户填HTTPS根地址/Key，短信、拨号、系统通话界面、声音与设置 | `ios/`；最终用户入口 |

```mermaid
flowchart LR
  A[iOS 随行号] -->|HTTPS / App Key| P[HTTPS 反代]
  W[测试网页 / 管理员] -->|账号密码 / 会话| P
  P --> S[统一服务 voice-web]
  S -->|HTTP / AT队列 / 短信| H[HiDeck]
  H --> M[4G 模块 / SIM：EC20 或 QDC507]
  S -->|声音：EC20 走串口，QDC507 走 ALSA＋临时路由| M
  S -->|真实来电／固定短信推送| R[发布者中继]
  A -.->|经NAS提交应用证明与确认| R
  R --> N[Apple APNs]
  N -->|PushKit／CallKit| A
  S -.->|自行签名可选直接APNs| N
```

外部只暴露HTTPS业务入口；Unraid管理API、HiDeck原服务和声音内部端口不直接公网开放。App Key仅是自有API设备凭据。部署者控制服务器、SIM、通信资料与Key，GitHub仓库和App Store分发不承载用户短信/录音。

电话控制始终经HiDeck统一AT队列，声音通道按模块不同：EC20 走模块 USB 串口，QDC507 走宿主ALSA和模块临时驱动；单模块单通话。两种模块用同一个服务程序，只有配置不同，App 接口完全一致。HiDeck原生电话页不是本服务API，也不代表当前模块已经具备其原生QMI/WebRTC声音路径。第三方驱动/bridge不能称作本项目自研，许可与版本见 [硬件说明](hardware.md)。

公共仓库是唯一源码。`../private/`保存原始/生产配置、签名、日志与装机测试材料；不提交、不复制成另一套源码。日常开发使用同仓库develop，测试产物在仓库外private/testing，验收后合main。流程详见 [发布](releasing.md)。

公共文档描述通用部署和验收能力，个人运行流水只留私有资料。官方App的当前版本见 [README](../README.md)，验收要求见 [需求与验收](requirements.md)。
