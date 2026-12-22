# 日常测试、正式发布与源码追溯

> 上架核验（2026-12-23）。App 0.2.3/build84 正式审核通过并自动发布：Apple 读回版本 `READY_FOR_SALE`。GitHub Release `app-v0.2.3` 由 prerelease 改为正式版并设为 Latest（仍指向 `d74059d`），`app-v0.2.2` 保留为历史版本。

> 服务端发布（2026-12-23）。发布 GitHub Release `server-v0.2.0`（服务端 0.2.0/build33，标签指向构建提交，安装包二进制与维护者 NAS 两条线路运行的一致；包内文档和脚本取自发布时的 main，与构建提交的 `server/` 源码相同）。新增支持 EC20，按“明显新能力升次版本”从开发编号 0.1.18 改为 0.2.0，功能代码与 0.1.18/build32 相同。发布前用 build32 完成标准音频测试三通（DJI 模块呼出、来电各一通，EC20 呼出一通），由 NAS 探针代替 App 端，App 本版没有改动；没有单独测 App 端麦克风与锁屏接听。Latest 仍为商店版 `app-v0.2.2`。

> 正式审核提交（2026-12-22）。维护者确认 App 0.2.3 测试版测试完成，按指令提交 App Store 正式审核：沿用已通过外部 TestFlight 的同一 build84（来源 `d74059d`），不重新打包。12:44（UTC+8）提交，版本与审核单均读回 `WAITING_FOR_REVIEW`，通过后自动发布；在售版本仍为 0.2.2/build81。描述、截图和历史演示附件沿用 0.2.2；更新“新功能”与审核说明，写明通知服务扩展在本机向用户自己的服务读取验证码、不经 Apple 推送或中继、可关闭。审核接入鉴权与电话 available／idle 核验通过。GitHub Release `app-v0.2.3` 上架前保持 prerelease，Latest 仍为 `app-v0.2.2`。服务端版本不变。

> 外部测试与服务端发布（2026-12-10）。App 0.2.3/build84 外部 TestFlight 审核已通过（Apple 读回 `APPROVED`、外部 `IN_BETA_TESTING`）。发布 GitHub Release `app-v0.2.3`（prerelease，指向原构建提交 `d74059d`）与 `server-v0.1.17`（服务端 0.1.17/build24，来源 `db700cb`，安装包二进制与维护者 NAS 运行的一致；包内部署脚本取自 `63c3ea1`，两提交 `server/` 源码相同）。Latest 仍为商店版 `app-v0.2.2`；0.2.3 正式商店审核由维护者试用后另行确认。

> 上架核验（2026-12-06）。App 0.2.2/build81 正式审核通过并自动发布：Apple 读回版本 `READY_FOR_SALE`、审核单 `COMPLETE`（具体通过时间接口未给出）。GitHub Release `app-v0.2.2` 由 prerelease 改为正式版并设为 Latest（仍指向 `b1011d0`），`app-v0.1.14` 保留为历史版本。iPad 按设备分工改装商店正式版，Production 锁屏来电以实测为准。

> 发布更新（2026-12-02）。App 0.2.2/build81 外部 TestFlight 审核已通过（Apple 读回 `APPROVED`、外部 `IN_BETA_TESTING`）。按维护者指令：同一 build81 提交 App Store 正式审核（版本与审核单均读回 `WAITING_FOR_REVIEW`，通过后自动发布；新增 13 英寸 iPad 截图，取自模拟器演示模式；描述和审核说明补充 iPad，历史演示附件沿用）；发布 GitHub Release `app-v0.2.2`（指向原构建提交 `b1011d0`）与 `server-v0.1.16`（服务端 0.1.16/build22，来源 `aa3395f`，安装包二进制与维护者 NAS 运行的一致）。上架 iPad 支持后不可撤回，已由维护者确认。

> 外部测试更新（2026-11-25）。App 0.2.2/build81 已经维护者确认通过 SE3 内测。使用同一 Production 构建提交外部 TestFlight 审核，Apple 状态为 `WAITING_FOR_BETA_REVIEW`，批准后自动分发。候选标签 `app-v0.2.2-rc-build81` 指向原构建提交 `b1011d0`。审核期间外部组可继续安装 0.2.0/build74。

> 状态核验（2026-11-10）：App 0.1.14/build71已上架（READY_FOR_SALE）。App 0.2.0/build74（支持iPad，来源c8f4a1c、候选标签app-v0.2.0-rc-build74）外部TestFlight审核通过（APPROVED、IN_BETA_TESTING），网友已可下载；同日发布GitHub Release app-v0.1.14（Latest，来源e28826c）与app-v0.2.0（prerelease，来源c8f4a1c），均不附服务包；0.2.0正式商店审核另行确认（上架iPad后不可撤回）。

> 已发布核验（2026-10-28）：App 0.1.13/build63的正式审核已完成，商店可下载；与原TestFlight正式构建相同，来源5c7b3ab。状态文档更新不改变原标签、构建号或产物来源。

> 正式审核更新（2026-11-06）：用户授权提交App 0.1.14/build71；复用已通过SE3并获外部TestFlight批准的同一Production构建，来源e28826c、候选标签app-v0.1.14-rc-build71。23:50（UTC+8）Apple版本与审核单均读回WAITING_FOR_REVIEW，通过后自动发布；当前商店仍为0.1.13/build63。审核接入鉴权及电话available／idle、截图、更新说明和历史演示附件已核验；未新增构建或独立构建证明，服务版本不变。


源码只维护在本仓库。日常开发使用本地 `develop` 分支；`main` 接收已完成手机开发测试的变更。未验证的本地分支不自动推送公开仓库。首次整理的提交只是准备稿，不能据此标记稳定版。

| 阶段 | 代码或产物 | 通过标准 |
|---|---|---|
| 本地开发 | develop；标明版本、提交及 dirty 状态 | 源码检查、构建、相关自动测试 |
| 手机开发测试 | 开发签名 IPA；可放仓库外的 private/testing | 用户按验收单验证新身份和真实功能 |
| 合入 main | 同一轮已验证源码；保留验证记录 | 未决项明确，修改已提交，暂存隐私检查通过 |
| 正式候选 | 固定 main 提交/候选标签；Release、production APNs | TestFlight 使用该正式构建做真机验收 |
| 正式发布 | TestFlight 已通过的同一正式构建 | 提交美区审核；发布对应 GitHub 标签与说明 |

## 当前标准流程（先看这里）

> 本节是现行做法；后文带日期的段落是历史记录，只用于追溯。

1. **开发**：在 develop 改代码，运行 `ios/scripts/check.sh`（及服务端 `go test`）与模拟器构建。
2. **升号**：App 新功能／修复用 `python3 ios/scripts/version.py --module ios --next`；明显新能力升次版本用 `--set X.Y.Z`（如0.2.0支持iPad）；同版本重打用 `--build-only`；服务端用 `--module server`。纯文档不升号。提交 develop，源码须干净。
3. **15Pro 开发包**：维护者私有发布工具一次完成开发签名打包、同身份／签名／设备覆盖核验、USB 覆盖安装读回，以及既有 Safari 开发安装页更新（先备份、核验失败自动恢复）。工具和签名资料不在本仓库。
4. **SE3 内部 TestFlight**：15Pro 用户确认通过后，同一干净提交 `--build-only` 打 Production 包上传，只关联 SE3 内部组（需当轮授权）。
5. **外部测试与 GitHub**：SE3 通过后合入 main、同步 GitHub，同一构建提交外部 Beta 审核（需当轮授权）；App Store 正式审核另行确认。

## 三个测试渠道与推进顺序（2026-10-14起）

| 顺序 | 设备／人群 | 包与安装方式 | 苹果审核 | 推送线路 | 连接的NAS |
|---|---|---|---|---|---|
| 1 | 15Pro与iPad mini（维护者） | 开发签名包，USB安装或既有Safari开发安装页 | 不需要 | Sandbox中继，维护者个人授权 | 维护者NAS |
| 2 | SE3（维护者） | 正式Production包，TestFlight内部测试组 | 不需要，Apple处理为VALID即可安装 | Production中继，与网友同一线路 | 维护者NAS |
| 3 | 网友测试组 | 与第2步同一正式构建，TestFlight外部测试组 | 需要Beta审核，批准后才更新 | Production中继 | 网友各自NAS及中继授权 |

- 按1→2→3推进，上一步用户确认通过后才进入下一步；未确认的结果不记通过。
- 设备分工（2026-11-08起）：iPhone 15Pro与iPad mini只参加第1步开发包测试；SE3只参加第2步内部TestFlight；iPad不加入TestFlight内部或外部组，App Store正式版上线后改装正式版，iPad的Production线路以正式版实测为准。临时例外（2026-11-10用户决定）：iPad mini经外部组装0.2.0/build74试用几天，顺便实测Production锁屏来电，之后下一轮开发测试再用开发包覆盖。内部组测试资格按接受邀请时TestFlight登录的Apple ID绑定（当前绑定SE3所用账号），与名单邮箱不必相同。
- 第1步通过后，从同一干净提交用`--module ios --build-only`递增构建号，打Production包上传内部TestFlight，只关联SE3内部组。SE3不安装开发包，以免Production线路无手机覆盖。
- 第2步通过后，按本文件合入main、同步GitHub，再将同一构建关联外部组并提交Beta审核；不重新打包。新产品版本的首个外部构建按需审核。
- 第3步先同步main／develop源码与候选标签，带服务安装包的GitHub Release在外部审核批准后再发布，避免网友先升级服务、App仍未更新；服务端须保持兼容上一外部App构建。
- 发布新的 App 或服务端、或 App 上架后，同步更新 README 的“App 和服务端怎么搭配”对照表。
- App 0.2.3 起设置页有「服务端有新版本」提示，链接到 GitHub `server-v` + `ServerCompatibility.latest`。外部审核批准后，当天发布该服务 Release，链接才能打开；新服务端增加 App 可见功能时，同步更新 App 的功能表（见 `ios/README.md`）。
- 第2步上传与第3步提交审核分别需要用户当轮明确授权；App Store正式审核另行确认。
- 本机无分发证书或Xcode未登录账号时，正式导出与altool上传使用Apple账号项目的App Store Connect API Key（`-authenticationKey*`云端签名）；凭据不进入本仓库。
- SE3通过只证明App与Production中继线路可用，不代表网友NAS配置或其各自授权通过。

开发签名包不能直接视为商店候选：Debug/Release、签名、权限与 APNs 环境不同。正式候选出现问题，回到 develop 修复、分配新版本并重新验证，不替换已经发布的版本内容。原生产服务、旧 App 与旧签名包不在本轮自动切换。

## 通话质量标准测试（2026-10-15起）

凡改动通话声音链路（App采音／播放、传输、服务端缓冲、模块音频参数），改动前后各按本流程测一次，以同一套数字对比；未做此测试不宣称音质或延迟改善。基线为2026-10-15两通（服务0.1.8、App build60）。

**准备**：A机（SE3）运行随行号，B机（15Pro）用系统电话号码接听；两机固定位置、相距约1米、听筒模式、音量中低；声源为两机麦克风旁持续播放的音乐，每段中间对着发声的一侧慢速数一段数（人声对照）。B机接通后开启系统通话录音。

**连续测试声源（2026-11-30起，标准动作）**：测“对方听你”方向时，A机不再外放音乐或人工数数，改由服务端测试音频代替A机麦克风：在服务数据目录放连续人声数数音频 `uplink-test-audio.raw`（S16LE、8 kHz、单声道，停顿不超过约0.1秒，循环播放），并写计划文件，只对与B机同号码的通话生效（格式见 `server/uplink_gap_test_plan.go`，每通开始时读取，无需重启服务）。号码须与参照通话完全一致，呼出和来电记录的号码格式可能不同（例如是否带86），两个方向要分别指定参照通话；参照通话的录音须仍在录音目录。拨通后放着即可，时长覆盖第64／144／224秒；测完删除计划文件。音频生成工具在仓库外的私有测试目录。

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

**10-15基线（服务0.1.8）**：Wi‑Fi通话≥150ms停顿0、最长95ms、underrun 0；热点≥150ms 15次（12次在开头20秒）、最长398ms；两方向无回音；往返约0.84–0.98秒；Wi‑Fi那通B机有约9.6秒数字全零掉声（热点那通为0，原因待人声复测）；模块SINR中位约1、最差-2。服务0.1.9（发声缓冲改造）以往返时延下降、掉声与停顿不劣化为通过标准。

**0.1.9复测（10-15 11:21／11:24）**：往返Wi‑Fi 640ms、热点580ms（各降约0.3秒）；Wi‑Fi≥150ms停顿0、underrun 0；热点≥150ms 10次、最长298ms、underrun 0，自适应缓冲补位约1.2秒、追赶舍弃约0.9秒；无回音。

## 日常操作

从本地 develop 修改代码，先运行模块检查。手机测试使用 `ios/scripts/archive.sh --testing`：Team、已有签名资产由开发者私有配置提供；默认本地输出，也可用 `SXH_BUILD_OUTPUT` 指向仓库外的测试目录。该脚本不注册账号、不安装手机、不上传、不部署服务器。

自动签名归档不强制指定 Apple Distribution；正式导出使用 `app-store-connect`，由 Xcode 选择分发证书及描述文件并重新签名。归档和导出默认只用本机已有签名资产。已授权 Xcode 用本机登录账号向 Apple 补配新 App 身份时，显式设置 `SXH_ALLOW_PROVISIONING_UPDATES=1`；仅签名模式支持，归档与导出都会启用 `-allowProvisioningUpdates`。这会访问 Apple 开发服务并可能创建/更新签名资产，仍不上传产物或改服务端 APNs。所需能力无法配齐时停止，不能跳过权限校验或使用旧 App 的描述文件代替。账号、Team 与诊断日志只留本机私有区。

测试构建的归档目录保存脚本生成的 `source.json`，另记测试项目和通过/待验结果。测试只能记录脱敏结论；真实短信、号码、Key、签名配置和 IPA 不进入仓库。新 App 身份需要先在 Apple 登记并配置本机签名；不能套用旧 App 的描述文件。

手机测试通过后，在没有未提交修改时将 develop 合入 main，固定提交并制作候选标签。App功能／修复更新使用 `python3 ios/scripts/version.py --module ios --next`；服务端使用 `--module server --next`，各自递增补丁版本。App同产品版本的新构建使用 `--module ios --build-only`，只递增内部构建号。App的权威配置为根Version.xcconfig，服务为server/Version.xcconfig；纯文档不升号。

候选及发布标签按组件分别制作，指向该产物的干净构建来源：App为`app-v<版本>[-rc-build<构建号>]`，服务端为`server-v<版本>[-rc-build<构建号>]`。服务端标签自服务0.1.11之后的下一次服务端发版开始；此前服务版本不补打标签，仍以发布说明和来源记录对应提交。

## 来源证据

`scripts/source-metadata.py` 从实际 Git HEAD 和工作区状态读取来源。未提交显示 uncommitted；脏源码显示 SHA-dirty 并不提供误导的源码链接。只有干净提交且 origin 为 GitHub 仓库时，才生成精确提交链接。此字段是可检查的构建记录，不是源码等价的独立密码学证明。

正式签名归档和服务正式候选要求干净提交。构建脚本在编译前冻结版本、源码和工具环境，编译后核对源码未变，再把文件相对路径、大小及 SHA-256 写入 `source.json`。构建中改动源码或版本时拒绝生成完成记录。记录需要从 Git 工作区构建，允许本地尚未提交的测试源码；产物目录使用 `.build/` 或仓库外私有目录。

App 关于页及服务 health 展示构建来源；完整来源记录在服务产物目录或 iOS 归档目录。清单必须引用该产物的构建记录：

```sh
python3 scripts/release-manifest.py <导出的IPA或服务二进制> --source-record <对应构建目录>/source.json --output <私有产物目录>/release-manifest.json
```

本地测试可加 `--testing`，其清单始终标记 testing。缺少完成的构建记录、文件名/相对路径不符或文件大小/哈希变化时拒绝生成；正式清单拒绝 testing、unsigned 及 dirty 来源。构建以后即使 HEAD、版本或本机环境已经改变，清单仍使用该次构建冻结的值，不能拿当前源码给旧包重新贴标签。旧产物没有这份记录时必须重新构建，不能补造来源。

清单记录源码、环境、产物 SHA-256 和版本，不包含 Team、Key、设备列表或本机绝对路径。清单默认只表示候选，不能因为文件存在就宣布已提交商店。`source.json` 与清单是可校验的构建流程记录，尚无独立签名或可信构建方背书，不能单独证明源码和商店包等价。

正式上架阶段应使用受保护构建流程，从固定标签一次构建、签名、导出；生成 GitHub artifact attestation 并在上传前验证。上传并提交该产物，保留私有上传回执，再将 TestFlight 与商店版本/构建号对应到公开来源清单。签名秘密仅放受保护环境，产物不得混入普通源码仓库。当前 verify workflow 只做检查和无签名构建：推送 main 与合并请求时自动运行服务端检查（隐私扫描、Go 测试、交叉编译）；iOS 检查需要 Xcode 27，GitHub 托管机器暂不具备，只在手动运行并勾选 ios 时执行，发布前由维护者在本机运行 `ios/scripts/check.sh` 与模拟器构建，不执行自动上架。

GitHub Release 公开标签、完整提交、版本、构建号、环境、脱敏摘要、变更和实际限制。已发布标签和产物不可原地替换，启用不可变发布和标签保护时使用 GitHub 当前支持的设置。

## 验证范围

[GitHub artifact attestations](https://docs.github.com/en/actions/concepts/security/artifact-attestations)把产物和构建工作流、源码提交联系起来；可复现构建还要求相同条件得到相同指定产物，本项目尚未实现或验收这种保证。

App Store 的设备适配与处理会改变分发包，不能把用户下载包与上传 IPA 的整体哈希不同直接判为源码不同，也不能仅凭哈希、版本号、商店签名或源码链接证明所有代码一致。[Apple 设备适配说明](https://developer.apple.com/documentation/xcode/reducing-your-app-s-size)。公开流程提供可追溯证据，避免宣称已完成商店下载包的独立等价验证。

从接通前音频更新起，App与服务分别采用三段产品版本，各组件自行递增；历史日期编号及原产物记录保持原值。源码预览可在用户明确授权下公开已冻结的develop提交并标记prerelease；不得据此声称main、真机、TestFlight或商店验收通过。正式发布仍按上文验收门槛执行。

0.1.2诊断候选按App与服务分别构建。日常开发验收目标包含15Pro和SE3，两机描述文件覆盖、同身份覆盖安装与配置保留分别核验。既有安装页已切换为Suixinghao新身份测试包，旧身份历史产物保留；后续更新核验同身份签名、设备覆盖及实际构建来源，再按软件更新默认部署范围更新安装页。不得继续发布旧源码，也不得把测试包当正式商店包。 Safari安装入口更新还须核对线上manifest.plist的title与IPA产品版本一致、bundle-version与IPA构建号一致，并核验下载IPA的SHA-256；不能只检查网页版本和构建号。


## 商店更新节奏（2026-10-10起）

日常已验收更新继续同步GitHub；App Store按周汇总变更，制作正式候选和提交前另行讨论确认。0.1.6／0.1.7及0.1.8拨号页面完成日常源码同步。后续用户于2026-10-10明确授权上传0.1.8 TestFlight，使用同产品版本的新正式构建build37；该次授权仅限TestFlight上传；2026-10-11另获双审核提交授权，结果见下方当前状态。每周节奏不代表自动创建定时任务或未经确认自动提交；正式候选仍按本文件的签名、来源和Production验收流程执行。


2026-10-11：用户追加授权的0.1.8/build37正式候选已上传TestFlight。干净来源dc6844e、候选标签app-v0.1.8-rc-build37；分发签名、Production权限及Apple VALID处理核验通过，既有内部组IN_BETA_TESTING。正式包已获SE3用户整体真机验收确认，逐项日志未提供；15Pro、Apple Watch及既有延期项不在本次确认范围。用户同日追加授权，已通过Safari将商店版本及构建更新至0.1.8/build37并再次提交；同一构建已提交TestFlight外部审核。Apple读回分别为WAITING_FOR_REVIEW与WAITING_FOR_BETA_REVIEW，尚未批准或上架。候选来源固定在该标签，后续文档提交不回改产物来源；未完成独立构建attestation。

2026-10-12核验：0.1.8/build37的TestFlight外部审核已通过（APPROVED），外部构建为IN_BETA_TESTING；App Store仍为WAITING_FOR_REVIEW，尚未上架。GitHub Release app-v0.1.8对应同一正式build37及原始干净来源dc6844e，历史Release保留；文档更新不重建软件或回改构建来源。


## 2026-10-13 内部测试渠道例外

用户明确要求本轮1／2／3／4同时提供15Pro网页开发包和SE3 TestFlight。开发App0.1.9/build39及服务0.1.5/build6来源为干净develop的eaf435a；Production内部测试build40为干净develop的8623a7d，正式分发签名与上传处理VALID，已关联既有SE3内部组并读回IN_BETA_TESTING。此次仅按明确渠道要求提前验证Production，不代表已通过开发真机验收，也未合main、推GitHub、提交App Store或外部测试审核。真实Apple证明、锁屏和声音仍待验；通过后恢复上文正式发布流程，不能把该例外视为以后自动提前发布的授权。

App0.1.9的自动开通新增登记昵称、随机NAS实例和App Attest验证数据，政策／PrivacyInfo已更新。后续正式商店提交前核对实际App Privacy声明及政策公开版本，不能仅因内部上传成功认为声明和正式审核已完成。


## 2026-10-13 两机反馈与网友测试发布

用户随后确认15Pro开发0.1.9/build39及SE3 TestFlight0.1.9/build40整体测试通过，逐项日志未提供；自动模式NAS真实App Attest绑定不由该反馈推定通过。用户追加授权更新GitHub并供网友组测试：公开版本为App0.1.9/build40、服务0.1.5/build6，GitHub采用prerelease；标签固定App build40原来源8623a7d，服务产物原来源eaf435a。保留旧包、旧标签与已上传产物，不重建或回改来源。对应源码及管理工具／文档同步main和develop，自动绑定验证边界明确。

既有外部组17人关联build40并已提交Beta审核，Apple读回WAITING_FOR_REVIEW（提交）及WAITING_FOR_BETA_REVIEW（构建），批准前不能宣称外部可安装；旧build37保留。本轮没有提交App Store、开启公共测试链接或重发邀请。


## 2026-10-14 音频路由开发候选

App0.1.10/build41用于锁屏免提、车载蓝牙及GitHub帮助入口验证。仅开发渠道；服务维持0.1.5/build6。执行完整iOS检查、实际VoiceAudio代码的模拟路由/恢复检查、模拟器编译和开发签名核验；真机锁屏/车机效果另验，未据此合main、推GitHub或上传TestFlight。更新既有开发安装页时沿真实安装按钮验证manifest、包版本与下载SHA，保留0.1.9/build39开发包回退。正式渠道继续按上文流程，之前build40的渠道例外不自动沿用。


2026-10-14追加：0.1.10/build41收到15Pro连接AirPods切换声音设备后挂断反馈，验收失败。build42仅完成中断兜底的内部归档，未分发。随后获取三份采音tap安装崩溃证据，App0.1.11/build43为针对采音重建的修复开发候选，执行完整检查、旧格式滞留/恢复/中断模拟、实际格式转换、编译及开发签名，沿实际网页按钮核验交付；AirPods、锁屏及车机真机复测待办。旧build41仅留档，可信回退仍选此前已整体通过的build39；正式渠道与服务不更新。

同日听筒回归：build43用户确认AirPods→扬声器成功，听筒失败；build44继续同产品版本分配新构建，补充优先输入与异步输出切换回归。build43来源保持，不以部分路线成功标记整轮通过。开发包按既有入口交付；正式渠道不变。

App0.1.12/build47撤回build41–46路由补偿，以0.1.9音频代码为基线重做声音设备切换；必过离线检查为scripts/voice-audio-route-check.py，真机按requirements中0.1.12验收项逐项确认。

同日build45处理显示误报与输出恢复：新增输入输出不一致的回归、输出端确认/有限补偿与全路由重建。本地DEBUG包增加96条上限的脱敏路由诊断，正式Release关闭；原构建编号/来源保留。普通听筒↔扬声器为必过回归，AirPods往返及实际双向声音仍独立真机验收，不能用页面勾选或API返回成功代替。

build45收到明确真机失败，不再以既有模拟通过宣称能用。build46使用提取的真实序列复现“提前成功、新引擎将Speaker切回HFP”，先验证旧源码失败，再验证原I/O恢复；手机专用会话及恢复蓝牙分别核验。45随后出现建立通话约15秒超时，未见本次音频激活记录，根因尚未确定。开发设备与既有安装入口先回退历史0.1.9/build39，保留原产物来源；build46只做本地候选，不安装或分发。候选须独立验证连续拨号、实际听筒/扬声器/AirPods双向声音、锁屏及持续通话质量后再交付，不能以回退安装通过记为拨号恢复。

2026-10-14追加：15Pro开发build59（切换设备重建）由用户确认先用，并授权推送SE3内部测试。同一代码以`--build-only`得到干净来源619d213的Production build60，本机无分发证书，沿用ASC API Key云端签名导出；签名与权限（aps production、calling-app、无get-task-allow、后台audio/voip）核验，altool上传、Apple VALID，仅关联SE3内部组。未合main、未推GitHub、未提交外部审核或App Store。

## 2026-10-15 第3步：build63外部审核

15Pro开发build62与SE3内部build63（同代码，来源5c7b3ab）切网通过后，按用户授权develop快进合入main并同步GitHub，候选标签app-v0.1.13-rc-build63。外部组只保留最新候选：build63提交Beta审核；此前待审的build53因App Store Connect API不支持撤回审核，改为移出外部组（批准后也不分发），未使其失效。带服务0.1.11安装包的GitHub Release在build63外部审核批准后发布；网友NAS需升级服务0.1.11才有完整切网修复。

## 2026-10-16 build63外部批准与GitHub Release

build63外部Beta审核通过，Apple读回外部IN_BETA_TESTING；外部组另开公开链接（上限50人）。GitHub prerelease app-v0.1.13指向App build63来源5c7b3ab，附服务0.1.11/build12安装包（来源68dec03，二进制与维护者NAS运行版本SHA-256一致，未重建；服务清单channel为testing）、两份清单及SHA256SUMS。App Store 0.1.8仍为WAITING_FOR_REVIEW。

## 2026-10-18 服务0.1.12独立GitHub Release

服务0.1.12/build13修复中继地址缺失提示和旧空endpoint自愈，独立GitHub prerelease `server-v0.1.12`指向冻结来源ad92879。附件为Linux amd64安装包、服务清单及SHA256SUMS；GitHub回下载校验通过，包内二进制与维护者NAS当前运行文件一致。真实中继入口、账号和密钥未写入公开仓库或安装包，测试者按维护者通知配置Production入口。

## 2026-10-19 服务0.1.13独立GitHub Release

服务0.1.13/build14修复用户主动解除后无法重新开通：同一NAS重新申请须再次通过App确认并取得新凭据，旧凭据永久失效；发布者管理员撤销仍永久阻断，配额按唯一NAS实例计数。独立GitHub prerelease `server-v0.1.13`指向冻结来源9fac78a；附件为Linux amd64安装包、服务清单及SHA256SUMS，包内二进制与维护者NAS及两套测试中继运行文件一致。iOS App未修改或升版；真实中继入口、账号和密钥不进入公开仓库或安装包。

## 2026-10-21 服务0.1.14默认官方中继

本轮仅改NAS服务及部署文档，App代码、版本和签名不变。新增公开默认中继sxhpush.jphr.cc，已有注册域名及授权保留；15Pro开发Sandbox保持维护者旧入口，SE3 TestFlight及后续Production由维护者明确迁移至新别名。验证默认及原路由兼容、授权拒绝、双环境HTTPS和NAS配置；不将别名上线或合成测试视为真实来电/锁屏送达通过。服务单独构建、来源冻结，并按server-v0.1.14发布安装包。

## 2026-10-24 build63正式商店重新提交

用户明确授权使用现有0.1.13/build63替换原正式审核0.1.8/build37。构建来源仍5c7b3ab，不重新打包、上传、升号或改变历史标签／清单。核验Apple VALID及商店可用、内部／外部IN_BETA_TESTING；更新商店版本关联、描述和审核备注，核对已发布隐私标签及支持页，发送2.1／1.5／2.1(b)逐项答复。现有演示附件标明为历史build37材料，未伪造新版录像。原提交于2026-10-24 13:30:56 UTC重提成功，Apple版本及提交读回WAITING_FOR_REVIEW，保持审核通过后自动发布；尚未批准／上架。私有原值、答复、只读接入核验与API回执在项目本地testing材料，不进入公开仓库；正式候选的原始来源不因文档同步而变化。
