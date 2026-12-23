# 官方推送中继

本页写中继的安全设计、接口和发布者部署方法，给开发者和中继维护者看。**普通用户只需看[开通锁屏推送](automatic-push.md)。**

Production 和 Sandbox 两套中继都在运行，锁屏来电、接听和短信提醒已在维护者的 iPhone 和 iPad 上确认。中继返回成功只表示 Apple 已接受推送，每套自建环境仍需自己验证一次锁屏来电。

## 数据流与授权

```text
真实来电 → 用户的 NAS 取得 call_id → 中继（固定 topic）→ APNs → iPhone 系统来电界面
新短信   → 用户的 NAS 发出固定提醒     → 中继（固定 topic）→ APNs → iPhone 通知
```

- 短信提醒的文案固定为“收到新短信，点开查看”，带 `mutable-content` 标记。App 的通知服务扩展据此在手机本地向用户自己的服务读取验证码。声音、号码、联系人和短信正文都不经过中继。
- 三种凭据互相独立：App Key 只用于用户自己的服务；`sxr_` 后端凭据只用于访问中继；Apple `.p8` 私钥只由发布者持有。App 不接触后两种。
- 每把后端凭据只对应一个环境，Production 和 Sandbox 是两个独立进程。topic 固定为 `com.junpo.suixinghao`，不接受客户指定 topic、URL 或推送内容。
- 中继无法证明蜂窝来电确实发生。用户服务器属于可信发起方，发布者发现滥用可立即撤销其授权。不得用虚构来电测试连通性。

## 接口

`POST https://<中继域名>/push-relay/v1/push`

请求头为 `Authorization: Bearer <后端凭据>` 和 `Content-Type: application/json`。请求体最多 1024 字节，不允许未知字段、查询参数或多余内容。

| 字段 | 要求 |
|---|---|
| `kind` | `voip` 或 `sms` |
| `token` | App 登记的 APNs token，64–256 位十六进制，长度为偶数 |
| `environment` | `sandbox` 或 `production`，须与中继和授权一致 |
| `call_id` | `voip` 必填，32 位小写十六进制；`sms` 不传 |

| 返回 | 含义 |
|---|---|
| 200 `{"apns_status":200}` | APNs 已接受，或同一事件近期已成功发送 |
| 400 | 请求或环境错误 |
| 401 | 授权失效 |
| 409 | 同一事件正在发送 |
| 429 | 限流 |
| 502 | APNs 拒绝或暂不可达，只返回有限的错误类型 |

- **限流**：每个后端每分钟最多 120 次请求、20 次推送，全局最多 8 个 APNs 并发。
- **去重**：同一设备和 `call_id` 的成功来电 5 分钟内去重，短信提醒 10 秒内去重。去重只在内存里，重启会清空，不保证恰好送达一次。
- `GET /push-relay/health` 只返回程序版本和环境，不代表 Apple 凭据、token 或锁屏可用。

## 自动开通

1. NAS 管理员在网页上申请，NAS 生成随机实例身份（Ed25519），向中继发起绑定。
2. 官方 App 通过该 NAS 的有效 App Key 取得绑定请求，用户确认后提交 Apple App Attest 证明。
3. 中继验证 NAS 签名和 App 证明，签发该实例的独立授权。
4. NAS 认证领取，保存为本机 0600 文件 `relay-auto-<环境>.json`。App 不取得中继凭据。

安全规则：

- **绑定**有效 10 分钟。请求带时间和随机 nonce，时间偏差不超过 60 秒，nonce 保留 120 秒防重放。
- **App 证明**核对证书链、nonce、App ID、环境、公钥和计数；开发环境与 Production 分离。证明失败就拒绝自动签发，不用固定口令或客户端自报信息绕过。
- **授权**有效 90 天。NAS 每 30 分钟检查，最多每天续期一次，剩余不足 60 天才延长；过期后 7 天内可恢复。
- **撤销**：用户主动解除后旧凭据永久失效，可用新挑战重新开通；发布者撤销则永久阻断该实例。
- **配额**：每个 App 证明密钥最多关联 3 个 NAS 实例，同一实例不重复计数；每套中继最多 1000 条授权记录和 1000 个待绑定请求；每个来源每分钟最多 20 次开通请求。App 重装可能产生新的证明密钥，所以这不是实名或设备总量限制。
- **没有做到的**：尚未接入 Apple 的欺诈风险评估，不能证明物理设备唯一，也不能证明模块在线或来电真实。

接口路径和状态值见 [API](API.md#官方推送开通服务015)。

## 用户服务端的地址与凭据

- 内置默认地址：Production 为 `https://sxhpush.jphr.cc/push-relay/v1/push`，Sandbox 为 `https://sxhpush.jphr.cc/sandbox/push-relay/v1/push`。地址公开不代表有推送权限。
- **优先级**：显式的环境配置 → 旧的通用配置 → 已保存的自动授权原地址 → 内置默认。只填手工 Key 而缺 URL 时拒绝推送，不借用默认地址。
- **已注册的旧中继域名继续可用**，升级不会自动迁移。要把已有的自动授权换到新地址，先确认两个地址是同一官方中继、电话空闲并已备份，再同时修改该环境的 URL 配置和 `relay-auto` 文件里的 `endpoint`，保留 seed、credential、grant_id 和期限。不能把凭据迁移到别人的中继。
- **手工凭据**仍然兼容并优先使用，配置见 [relay-client.env.example](../deploy/unraid/examples/relay-client.env.example)。URL 和凭据文件必须同时有效。
- **两个环境并用**：分别用 `VOICE_WEB_PUSH_RELAY_URL_SANDBOX`／`_PRODUCTION` 和 `VOICE_WEB_PUSH_RELAY_KEY_FILE_SANDBOX`／`_PRODUCTION` 配置，按手机登记的环境选择，不互相借用。
- **不用中继**：自行签名的 App 不配置中继时，由自己的服务直连 APNs，见 [apns-self-build.env.example](../deploy/unraid/examples/apns-self-build.env.example)。

服务只向有效 App Key 关联的设备推送，撤销 App Key 后不再向该设备发起新推送。

## 发布者部署

1. 使用独立的私有数据目录和进程，不启动模块服务，不接触 AT 口和声卡。程序由 `server/build.sh` 从干净提交构建。
2. 按 [publisher-relay.env.example](../deploy/unraid/examples/publisher-relay.env.example) 配置 APNs 授权，私钥文件权限 0600，不能用 App Store Connect 管理 Key 代替。
3. Linux VPS 用[独立容器](../deploy/relay/README.md)，Unraid 用 [relay-service.sh](../deploy/unraid/relay-service.sh)。
4. 反代只开放 `/push-relay/`，其余返回 404；请求体上限 32 KiB（供 App 证明使用，推送接口仍限 1024 字节）；关闭访问日志和缓存，按来源限流，不能弹浏览器人机验证。中继端口只对反代开放，配置和数据目录不得映射为静态文件。
5. 开启自动开通：设置 `VOICE_WEB_RELAY_AUTO_ENROLL=1` 和 `VOICE_WEB_APP_ATTEST_APP_ID=<App ID 前缀>.com.junpo.suixinghao`。程序内嵌的是 [Apple 公开根证书](https://www.apple.com/certificateauthority/Apple_App_Attestation_Root_CA.pem)，不是私钥。
6. 自动凭据由 `relay-enrollment-secret` 派生，这个文件必须 0600 并受控备份；授权库只保存摘要，丢失主秘密后无法从摘要恢复凭据。

### 授权管理

以下命令在中继所在机器上逐条执行，不要并行：

```sh
VOICE_WEB_DATA_DIR=<私有中继目录> ./voice-web relay-issue <后端名称> production <新建的私有凭据文件>
VOICE_WEB_DATA_DIR=<私有中继目录> ./voice-web relay-revoke <授权ID>
VOICE_WEB_DATA_DIR=<私有中继目录> ./voice-web relay-export <新的私有导出文件>
```

凭据只写入新文件，不打印。撤销对后续请求立即生效，已交给 APNs 的推送无法撤回。导出内容不含凭据、摘要、私钥和证明密钥，可以合并进本地私有材料，不会覆盖人工备注：

```sh
python3 scripts/sync-relay-ledger.py --ledger <私有JSON> --material <私有材料.md>
```

台账保留撤销历史，每条授权保存最近 128 条生命周期事件。登记昵称是用户自报的，不能当作实名或人数统计。

### 升级与回退

- 升级前备份镜像、环境配置和授权库，两个环境分别操作，不回滚用户后续产生的授权。
- 只有 0.1.13 及以上的中继支持“主动解除后重新开通”。这类授权产生后，不要单独把中继退回更旧的版本，否则新授权会被历史撤销记录挡住。
- 更旧的中继不认识期限和撤销字段，不能直接读取当前授权库。必须回退时，先关闭自动开通入口，再导出有效授权供旧版使用，不能还原旧授权库让已撤销的 Key 重新生效。
- 官方 App 只能走中继，没有直连 APNs 的回退办法。

## 隐私

中继只在处理请求时接触设备 token、随机 call_id 和环境，不落盘；去重用的摘要在内存里最多保留 5 分钟。长期保存的只有授权记录：登记昵称、NAS 实例和公钥、App 证明的密钥编号和公钥、签发与续期撤销时间。反代仍会接触连接 IP，发布者要关闭访问日志并核对托管平台的保留策略。对外的说明以[隐私政策](privacy-policy.md)为准。
