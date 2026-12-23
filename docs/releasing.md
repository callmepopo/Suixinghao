# 发布流程与源码追溯

本页写现行的开发、测试和发布做法。各版本实际的发布时间、审核结果和验收记录见[变更记录](../CHANGELOG.md)与 [GitHub Releases](https://github.com/callmepopo/Suixinghao/releases)。

## 分支与版本

- 源码只在本仓库维护。日常在 `develop` 开发；手机测试通过后合入 `main`，`main` 是公开版本。
- App 和服务端分别编号，只升实际改动的那个，只改文档不升。App 版本在根目录 `Version.xcconfig`，服务端在 `server/Version.xcconfig`，都用脚本修改：

  | 情况 | 命令 |
  |---|---|
  | App 新功能或修复 | `python3 ios/scripts/version.py --module ios --next` |
  | App 同版本重新打包 | `python3 ios/scripts/version.py --module ios --build-only` |
  | 明显的新能力，升次版本 | `python3 ios/scripts/version.py --module ios --set X.Y.Z` |
  | 服务端 | 同上，改为 `--module server` |

- 标签按组件制作，指向产物的干净构建提交：App 为 `app-v<版本>[-rc-build<构建号>]`，服务端为 `server-v<版本>[-rc-build<构建号>]`。已发布的标签和产物不原地替换。

## 当前标准流程

1. **开发**：在 `develop` 改代码，运行 `ios/scripts/check.sh`、服务端 `go test` 和模拟器构建。
2. **升号并提交**：源码须干净。
3. **开发包真机测试**：开发签名包装到维护者的测试机，用户确认通过。
4. **内部 TestFlight**：从同一干净提交用 `--build-only` 打 Production 包，只关联内部组。
5. **外部 TestFlight 与 GitHub**：合入 `main` 并同步 GitHub，同一构建提交外部 Beta 审核。
6. **App Store**：同一构建提交正式审核，不重新打包。

第 4 步上传、第 5 步提交外部审核、第 6 步正式审核，都要维护者当次明确授权。发现问题就回到 `develop` 修复、分配新版本并重新验证。

## 三个测试渠道与推进顺序

| 顺序 | 设备／人群 | 安装包 | 苹果审核 | 推送线路 | 连接的 NAS |
|---|---|---|---|---|---|
| 1 | iPhone 15 Pro、iPad mini（维护者） | 开发签名包，USB 或开发安装页 | 不需要 | Sandbox | 维护者的 |
| 2 | iPhone SE3（维护者） | Production 包，TestFlight 内部组 | 不需要 | Production | 维护者的 |
| 3 | 网友测试组 | 与第 2 步同一构建，TestFlight 外部组 | 需要 Beta 审核 | Production | 网友各自的 |

- 按 1→2→3 推进，上一步确认通过后才进入下一步。
- SE3 不装开发包，保证 Production 线路始终有设备覆盖。iPad 不加入 TestFlight，正式版上架后改装正式版，iPad 的 Production 线路以正式版实测为准。
- SE3 通过只证明 App 与 Production 中继可用，不代表网友的 NAS 配置和授权没有问题。
- 开发包与商店包的签名、权限和推送环境不同，不能互相代替。

## 发布时要同步的事

- **服务端**：新服务端须兼容上一个外部 App 版本。服务端 Release 附 Linux amd64 安装包、来源清单和 `SHA256SUMS.txt`，包内程序要与维护者 NAS 上验证过的一致。
- **先后顺序**：带服务端安装包的 Release 在 App 外部审核批准后再发布，避免用户先升级服务端而 App 还没更新。App 的“服务端有新版本”提示会链接到 `server-v<ServerCompatibility.latest>`，对应的 Release 要在 App 批准当天发布，否则链接打不开；功能表的维护见 [iOS 说明](../ios/README.md#服务端版本提示)。
- **Latest 标记**：跟随 App Store 在售版本。服务端以及仍在 TestFlight 或审核中的 App 标为 Pre-release；App 上架后改为正式版并设为 Latest。
- **首页**：发布新的 App 或服务端、或 App 上架后，更新 [README 的“版本”一节](../README.md#版本)。
- **变更记录**：写明变化、验证结果、没有验证的部分和回退方法。
- **商店资料**：功能、权限或数据流变化时，同步隐私政策、App Privacy 和审核说明，见 [App Store 说明](app-store.md)。

## 通话质量标准测试

凡改动通话声音链路（App 采音／播放、传输、服务端缓冲、模块音频参数），改动前后各按本流程测一次，用同一套数字对比；没做这个测试，不宣称音质或延迟有改善。

**准备**：A机（SE3）运行随行号，B机（15Pro）用系统电话号码接听；两机固定位置、相距约1米、听筒模式、音量中低；声源为两机麦克风旁持续播放的音乐，每段中间对着发声的一侧慢速数一段数（人声对照）。B机接通后开启系统通话录音。

**连续测试声源（标准动作）**：测“对方听你”方向时，A机不再外放音乐或人工数数，改由服务端测试音频代替A机麦克风：在服务数据目录放连续人声数数音频 `uplink-test-audio.raw`（S16LE、8 kHz、单声道，停顿不超过约0.1秒，循环播放），并写计划文件，只对与B机同号码的通话生效（格式见 `server/uplink_gap_test_plan.go`，每通开始时读取，无需重启服务）。号码须与参照通话完全一致，呼出和来电记录的号码格式可能不同（例如是否带86），两个方向要分别指定参照通话；参照通话的录音须仍在录音目录。拨通后放着即可，时长覆盖第64／144／224秒；测完删除计划文件。音频生成工具在仓库外的私有测试目录。

**两通电话**（位置不动）：
1. Wi‑Fi通话：A机连Wi‑Fi，拨B机，约8–10分钟。
2. 蜂窝通话：A机连B机个人热点（A机无SIM时以此模拟固定位置蜂窝；诊断中手机网络仍显示wifi），同样流程，约3分钟。

每通分两段：前段B机静音（只测A→模块→B方向，即“对方听你”），后段改为A机静音（只测B→模块→A方向）。记录接通、切换静音、挂断的时间（到分钟即可）；B机录音导出放仓库外私有测试目录。

**分析项（只读，数字对比）**：
- 手机→服务器：receive_gaps（≥60/150/300ms次数）、最长到达间隔、模块underrun次数；手机网络类型与net_change。
- 模块信号：通话期间SINR中位／最差、RSRP中位。
- 对方实际听感：服务器上行录音与B机录音按包络对齐，统计“服务器有声而B机为数字全零”的掉声时长；增益差。
- 回音：B机静音段，模块送回A侧的声音应为静音；A机静音段，B机录音中的声音应早于模块回传（本机麦克风）而非晚于（回声）。
- 延迟：A机静音段中，B机录音相对模块回传的提前量＝服务器↔模块↔B机往返时延。

**参考基线**（2026-10-15，DJI 模块，服务端 0.1.9）：

| 项目 | Wi‑Fi | 热点（模拟蜂窝） |
|---|---|---|
| 往返时延 | 640 ms | 580 ms |
| 150 ms 以上停顿 | 0 次 | 10 次，最长 298 ms |
| 模块断流（underrun） | 0 | 0 |
| 回音 | 无 | 无 |

EC20 的测试结果见[硬件说明](hardware.md#ec20-串口语音依据与细节)。

## 构建与签名

- 手机测试包用 `ios/scripts/archive.sh --testing`，商店包用 `--signed`，参数见 [iOS 说明](../ios/README.md#签名与归档)。
- 服务端用 `bash server/build.sh`，正式候选加 `--require-clean`。
- 脚本不注册账号、不安装手机、不上传，也不部署服务器。本机没有分发证书时，正式导出和上传使用 App Store Connect API Key；所需权限配不齐就停止，不能跳过校验或套用别的描述文件。
- 账号、Team、签名资料、IPA 和验收日志只留在仓库外的私有目录。更新开发安装页后，要核对线上 `manifest.plist` 的版本号、构建号和 IPA 的 SHA‑256，不能只看网页文字。

## 来源证据

`scripts/source-metadata.py` 从实际的 Git 提交和工作区状态读取来源。没有提交的显示 uncommitted，有未提交修改的显示 `<提交>-dirty` 且不提供源码链接；只有干净提交并且 origin 是 GitHub 仓库时，才生成精确的提交链接。

构建脚本在编译前冻结版本、源码和工具环境，编译后核对源码没有变化，再把文件相对路径、大小和 SHA‑256 写入 `source.json`。构建中改动源码或版本时，不生成完成记录。发布清单必须引用这份记录：

```sh
python3 scripts/release-manifest.py <IPA 或服务端程序> --source-record <构建目录>/source.json --output <私有产物目录>/release-manifest.json
```

- 本地测试加 `--testing`，清单会标记为 testing。正式清单拒绝 testing、未签名和 dirty 来源。
- 缺少构建记录，或文件名、大小、SHA‑256 不符时拒绝生成。旧产物没有记录的要重新构建，不能补造来源，也不能拿当前源码给旧包重新贴标签。
- 清单不含 Team、Key、设备列表和本机路径。清单存在只表示候选，不表示已经提交商店。

App 关于页和服务端健康接口会显示构建来源。

### 能证明什么，不能证明什么

- `source.json` 和清单是可核对的构建记录，没有独立签名，不能单独证明源码与商店包等价。
- App Store 会为不同设备重新处理安装包（[Apple 说明](https://developer.apple.com/documentation/xcode/reducing-your-app-s-size)），用户下载的包与上传的 IPA 哈希不同是正常的，也不能凭版本号或商店签名证明代码完全一致。
- [GitHub 构建证明](https://docs.github.com/en/actions/concepts/security/artifact-attestations)和可复现构建都还没有实现。

## 自动检查

推送 `main` 和提交合并请求时，GitHub 自动运行隐私扫描、`go test -race`、`go vet` 和服务端交叉编译。iOS 检查需要 Xcode 27，GitHub 托管机器暂时没有，由维护者发布前在本机运行 `ios/scripts/check.sh` 和模拟器构建，也可以手动触发工作流并勾选 ios。自动检查不执行上架，也不能代替真机验收。
