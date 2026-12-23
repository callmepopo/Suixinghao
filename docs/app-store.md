# App Store 上架说明

记录官方 App 的分发状态、边界和提交前要核对的事项。发布步骤见[发布流程](releasing.md)，历次提交和审核结果见[变更记录](../CHANGELOG.md)。

## 分发状态

| 项目 | 现状 |
|---|---|
| 下载 | [App Store](https://apps.apple.com/us/app/id6820851330)，免费，当前版本见[首页](../README.md#版本) |
| 地区 | 美国、中国香港、中国台湾、印度、土耳其、菲律宾。不含中国大陆，新地区不自动开放 |
| 设备 | iPhone 和 iPad，iOS／iPadOS 18 及以上。iPad 支持上架后不能撤回 |
| 类别与评级 | 工具，4+ |
| 身份 | Bundle ID `com.junpo.suixinghao`，通知服务扩展 `com.junpo.suixinghao.NotificationService` |

增加地区在 App Store Connect 的“定价与供应状况”里设置，已上架的版本不用重新送审（[Apple 说明](https://developer.apple.com/help/app-store-connect/manage-your-apps-availability/manage-availability-for-your-app-on-the-app-store/)）。

## 开源与商店分发

源码公开、用户从商店安装 App、再填写自己的服务地址，这种模式有先例，例如 [Nextcloud iOS](https://github.com/nextcloud/ios)。开源与 Apple 的签名、审核是两回事。

| 使用方式 | 锁屏推送由谁负责 |
|---|---|
| 从 App Store 安装官方 App | 发布者。推送经[官方中继](push-relay.md)转发，发布者持有 APNs 私钥，不分发给用户 |
| 自己构建并签名 | 用户自己。注册自己的 App ID，用自己的 Apple 推送密钥配置服务，不能使用官方中继 |

没有取得中继授权的服务只有前台功能，不能承诺锁屏来电。

## 提交前核对

1. **构建**：使用已经通过 TestFlight 真机验收的同一正式构建，不重新打包。
2. **文案与截图**：写明需要自建服务、4G 模块和 SIM 卡，以及当前限制。截图只用虚拟数据，iPad 要有 13 英寸截图。
3. **隐私**：[隐私政策](privacy-policy.md)、`PrivacyInfo.xcprivacy` 和 App Privacy 问卷要与实际数据流一致。目前声明用户 ID、设备 ID 和其他使用数据，均用于 App 功能；不能填“无数据收集”。
4. **审核接入**：提供可用的测试服务、专用 App Key 和硬件演示附件。凭据只写在 Apple 审核说明里，不进入仓库。
5. **权限用途**：CallKit／PushKit、麦克风、通知、通讯录和后台模式的说明与实际一致；VoIP 推送只用于真实来电。
6. **支持页**：商店的支持网址指向 [support.md](support.md)，隐私政策网址指向 [privacy-policy.md](privacy-policy.md)，这两个文件不能改名或移动。

审核员问过的问题和答复要点：通讯录只在本地匹配，不上传、不保存；App、服务端代码和官方中继都免费，没有订阅或功能解锁；App Key 是用户自己服务的访问凭据，不是付费激活码。

提交规范见 [App Review Guidelines](https://developer.apple.com/app-store/review/guidelines/) 和[上传构建](https://developer.apple.com/help/app-store-connect/manage-builds/upload-builds/)。自有代码的 MIT 许可不覆盖 HiDeck、GPL 驱动和 Apple 协议。
