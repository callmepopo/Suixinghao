# 部署手册（给执行部署的 AI）

> **读者**：替用户执行部署的 AI。人类读者先看[首页的硬件对比](../../README.md#选择模块)，再把本页链接交给自己的 AI。
>
> **先拿到整个仓库**：本页会引用 `docs/` 等目录里的文件，请先 `git clone https://github.com/callmepopo/Suixinghao.git`，不要只读这一页。服务端安装包里也附带本页，但不含 `docs/`。仓库根目录的 `AGENTS.md` 是给项目维护者的，不适用于部署。
>
> **完成标准**：用户能用随行号 App 通过 HTTPS 打电话、收发短信，锁屏能收到来电提醒，NAS 重启后自动恢复。第 7 节全部通过才算完成。

本项目把一块插着 SIM 卡的 4G 模块接到 NAS 上：

```text
iPhone 随行号 App ──HTTPS──> 反代 ──> 随行号服务 voice-web（7581）──> HiDeck 容器（7577）──AT──> 4G 模块
                                         ├──通话声音（EC20 走 USB 串口；QDC507 走 USB 声卡）──> 4G 模块
                                         └──HTTPS──> 官方推送中继（美国，经 Cloudflare）──> Apple 推送 ──> iPhone 锁屏提醒
```

两种模块**只装一种**：**A. 移远 EC20（推荐）** 或 **B. DJI QDC507（备选）**。App、服务程序、HTTPS 和推送步骤完全相同，只有第 4 节不同。

## 0. 执行规则

1. **先读完本页再动手**，按顺序做。每步有“预期”，结果不符就停下按“不符时”处理，不要跳过，也不要靠猜继续。
2. **以下操作必须先向用户说明影响并得到明确同意**：
   - 向模块发送任何**写入**类 AT 指令；转换 USB 身份；开启 ADB、root 或 USB 声卡；修改 IMS、APN；
   - 拨打电话、发送短信；
   - 改动用户已有的反代、防火墙、代理、开机脚本或其他容器；重启 NAS。
3. **禁止**：
   - 刷任何固件（尤其严禁给 QDC507 刷标准 EG25-G 固件）；
   - 把 HiDeck 换成 `latest`、`2.1` 或其他版本；
   - 把 7577、7581 端口或 NAS 管理页直接开放到公网；
   - 在对话、日志或 Issue 里输出密码、App Key、手机号、短信、IMEI、卡号（ICCID／IMSI）、推送令牌。需要确认时只说“有／无”或长度。
4. **不覆盖已有数据**。目标目录或文件已存在时先备份，并告诉用户。
5. 环境不在“已验证”范围时，明确告诉用户“这个组合没有人验证过”，由用户决定是否继续；不要把推测说成已支持。
6. App Key 的签发、App 内的确认、真实通话的听感，只有用户本人能完成，到时停下来说清楚要他做什么。

## 1. 一次问清用户

动手前把下面的问题一次问完：

| 问题 | 用途 |
|---|---|
| 模块是移远 EC20 还是 DJI QDC507？SIM 卡插好了吗？ | 决定第 4 节走 A 还是 B。准备买 DJI 且要打长电话的，先告知其[断声缺陷](../../docs/hardware.md#已知问题通话中对方周期性听不到你) |
| 有没有已解析到 NAS 的域名和有效 HTTPS 证书？用什么反代？公网端口是不是 443？ | 第 5 节。App 只接受 HTTPS |
| NAS 是否在中国大陆？有没有可用的 HTTP 或 SOCKS5 代理地址？ | 第 6 节。官方推送中继在美国，从大陆直接访问不稳定 |
| 是否需要通话录音？通话对方是否知情同意？ | 本手册默认按关闭部署（3.1） |
| iPhone 是否已从 [App Store](https://apps.apple.com/us/app/id6820851330) 安装“随行号”？ | 第 5、6 节 |
| （EC20）是否同意向模块写入一次短信上报口设置？ | 第 4 节 A，唯一一条常规写入 |

## 2. 探测环境（只读）

在 NAS 上以 root 运行：

```sh
. /etc/os-release 2>/dev/null; echo "系统=${PRETTY_NAME:-未知} 内核=$(uname -r) 架构=$(uname -m)"
for m in option usb_wwan usbserial; do
  if [ -d /sys/module/$m ]; then echo "驱动 $m 已加载"; elif modinfo $m >/dev/null 2>&1; then echo "驱动 $m 可加载"; else echo "驱动 $m 缺失"; fi
done
for c in bash flock curl jq perl docker; do command -v $c >/dev/null && echo "命令 $c 有" || echo "命令 $c 缺"; done
docker compose version >/dev/null 2>&1 && echo "docker compose 有" || echo "docker compose 缺"
for d in /sys/bus/usb/devices/*; do
  v=$(cat $d/idVendor 2>/dev/null) || continue
  case $v in 2c7c|2ca3) echo "模块 口=$(basename $d) 身份=$v:$(cat $d/idProduct) 产品名=$(cat $d/product 2>/dev/null) 串口=$(ls -d $d/*:1.*/ttyUSB* 2>/dev/null | wc -l)";; esac
done
ss -ltn | grep -E ':(7577|7580|7581) ' || echo "7577/7580/7581 端口空闲"
docker ps --format '{{.Names}} {{.Image}}' | grep -i hideck || echo "没有运行中的 HiDeck"
```

**系统怎么判断：**

| 结果 | 做法 |
|---|---|
| Unraid 7.3.4 或 7.4.1，x86_64 | 已验证（EC20 只在 7.4.1 上验证过）。照本页执行 |
| 其他 Unraid 7.x | 大概率可用，未逐一验证。告知用户后照本页执行 |
| Unraid 6.12 | 只有 QDC507 的历史记录，需要额外驱动插件，见[硬件说明](../../docs/hardware.md#qdc507-的驱动获取与校验)。建议先升级到 7.x |
| 其他 x86_64 Linux NAS（群晖、威联通、飞牛、TrueNAS、Debian 等） | **没有验证过**。必须同时满足：上面三个驱动都不是“缺失”；模块插上后有 4 个串口；Docker 能以特权模式运行并挂载 `/dev`；有 root 和开机自启手段；`bash`、`flock` 可用。满足则告知风险后继续，按[其他系统要改的地方](#其他系统要改的地方)调整；任何一项不满足就停下，告诉用户缺什么 |
| ARM（aarch64 等） | 发布包只有 amd64，未验证。停下告诉用户 |

**模块怎么判断：**

| 身份与产品名 | 模块 | 做法 |
|---|---|---|
| `2c7c:0125`，产品名 `Android`，4 个串口 | 移远 EC20 | 走 A |
| `2c7c:0125`，产品名 `Baiwang`，4 个串口 | DJI QDC507，已转换身份 | 走 B |
| `2ca3:4006` | DJI QDC507，未转换身份 | 停下，见 [B 的前提](#b-dji-第一代-4g-模块-qdc507备选) |
| 没有任何输出 | 没识别到 | 换 USB 口、直插机身、检查转接板是否插稳后重试；仍没有就停下 |
| 有模块但串口为 0 | 缺 `option` 驱动 | `modprobe option` 后重查；仍为 0 就停下 |
| 其他 | 未验证的模块 | 停下告诉用户 |

已经有运行中的 HiDeck 或 7577／7581 被占用时，不要新装第二份，先问用户现有部署的来历。

## 3. 公共步骤：服务程序和 HiDeck

后面的命令都用这几个变量，先按实际情况设好（新开终端要重新设置）：

```sh
SXH=/mnt/user/appdata/suixinghao     # 随行号服务目录
HD=/mnt/user/appdata/hideck          # HiDeck 目录
DOMAIN=voice.example.org             # 用户的域名；公网端口不是 443 时写成 域名:端口
DEV=sim1                             # 给模块起的设备 ID：小写字母、数字、连字符
```

### 3.1 取得服务程序

从 [Releases](https://github.com/callmepopo/Suixinghao/releases) 找最新的 `server-v*`，下载 `suixinghao-server-*-linux-amd64.tar.gz` 和 `SHA256SUMS.txt`。正式版和测试版 App 用同一个服务端，都装最新的；发布页标着 Pre-release 是正常的。**EC20 需要 0.2.0 或更高版本**；中国大陆的 NAS 直接从 GitHub 下载可能极慢或中断，可以用电脑或代理下载好再复制过去。没有合适的发布包时，按[服务 README](../../server/README.md) 从源码构建。

```sh
mkdir -p "$SXH/release" && cd "$SXH/release"     # 把两个文件下载到这里
sha256sum -c --ignore-missing SHA256SUMS.txt && tar xzf suixinghao-server-*-linux-amd64.tar.gz
# 预期：安装包一行显示 OK。显示 FAILED 就停下，多半是没下载完整，删掉重新下载
umask 077
cp voice-web deploy/unraid/service.sh "$SXH/"
cp deploy/unraid/examples/recording.json.example "$SXH/recording.json"
chmod 700 "$SXH" "$SXH/voice-web" "$SXH/service.sh"
```

`recording.json` 内容为 `{"enabled":false}`，即关闭录音。**不要删除这个文件**：文件缺失或损坏时服务会恢复为录音。只有用户明确要求且通话参与者同意时才改为 `true`。

### 3.2 启动 HiDeck（固定 2.1.24）

```sh
umask 077; mkdir -p "$HD/config" "$HD/data" "$HD/logs"
[ -e "$HD/config/config.yaml" ] && echo "已有配置，停下询问用户" || {
  pw=$(head -c 48 /dev/urandom | base64 | tr -dc 'A-Za-z0-9' | head -c 24)
  sed "s/REPLACE_WITH_A_PRIVATE_RANDOM_PASSWORD/$pw/" "$SXH/release/deploy/unraid/examples/hideck.yaml.example" > "$HD/config/config.yaml"; unset pw; }
HIDECK_DATA_DIR="$HD" docker compose -f "$SXH/release/deploy/unraid/docker-compose.yml" up -d
```

没有 `docker compose` 的 Unraid 改用 [DockerMan 模板](dockerman/README.md)，两种方式只用一种。

```sh
curl -s -o /dev/null -w '%{http_code}\n' http://127.0.0.1:7577/ping     # 预期：200（启动后等约 20 秒）
docker inspect hideck --format '{{index .Config.Labels "org.opencontainers.image.version"}} {{.Config.Image}}'
# 预期：2.1.24 开头，镜像为 yibaiba/hideck:2.1.24
```

版本不是 2.1.24 就停下，原因见[硬件说明](../../docs/hardware.md#hideck-固定版本)。登录账号是 `admin`，密码在 `$HD/config/config.yaml` 里，让用户自己去看，不要打印到对话里。

### 3.3 在 HiDeck 里添加模块

先定义三个辅助命令。它们用配置文件里的密码临时签发 5 分钟有效的凭据，不会显示密码：

```sh
hd_token() { perl -MDigest::SHA=hmac_sha256_hex -MMIME::Base64 -e '
  open my $f, "<", $ARGV[0] or die; my ($w, $p);
  while (<$f>) { if (/^web:\s*$/) { $w = 1; next } $w = 0 if /^\S/;
    if ($w && /^\s+password:\s*(.*?)\s*$/) { $p = $1; $p =~ s/^(["\x27])(.*)\1$/$2/; last } }
  die unless length $p; my $e = time + 300; print encode_base64("$e." . hmac_sha256_hex($e, $p), "")' "$HD/config/config.yaml"; }
hd() { curl -s --max-time 150 -X "$1" -H "Authorization: Bearer $(hd_token)" -H 'Content-Type: application/json' ${3:+--data-binary "$3"} "http://127.0.0.1:7577/api$2"; }
at() { hd POST "/devices/$DEV/actions/at" "$(jq -n --arg c "$1" '{cmd:$c,timeout_ms:3000}')" | jq -r '.response // .message'; }
```

系统没有 `jq` 或 `perl` 时，本节改由用户在 HiDeck 网页（`http://NAS地址:7577`，只在内网打开）完成同样的操作。

```sh
# 1. 查看发现的模块（IMEI 只显示长度）
hd GET '/devices/discovered?with_imei=1' | jq -c '.devices[] | {usb_path, at_port, configured, imei_len:(.imei|length)}'
# 预期：一行，configured 为 false，imei_len 为 15

# 2. 添加它
imei=$(hd GET '/devices/discovered?with_imei=1' | jq -r '[.devices[] | select(.configured|not)] | if length==1 then .[0].imei else empty end')
[ ${#imei} -eq 15 ] && hd POST /devices "$(jq -n --arg id "$DEV" --arg imei "$imei" '{config:{id:$id,name:$id,modem_imei:$imei}}')"; unset imei
# 预期：{"requires_restart":false,"started":true,"status":"ok",...}
sleep 20     # 等模块在 HiDeck 里启动

# 3. 关闭飞行模式（HiDeck 对新卡默认开启），同时保持 HiDeck 自己的电话和数据功能关闭
iccid=$(at 'AT+QCCID' | sed -nE 's/^\+QCCID: *([0-9A-Fa-f]+).*/\1/p' | sed 's/[Ff]*$//')
[ ${#iccid} -ge 18 ] || echo "没读到卡号，见下表"
[ ${#iccid} -ge 18 ] && hd PUT "/cards/$iccid/policy" '{"airplane_enabled":false,"network_enabled":false,"vowifi_enabled":false,"phone_mode":"wifi","data_strategy":"on_demand"}' | jq -c '{airplane_enabled,vowifi_enabled,phone_mode}'; unset iccid
# 预期：{"airplane_enabled":false,"vowifi_enabled":false,"phone_mode":"wifi"}

# 4. 等约 30 秒后检查
at 'AT+CPIN?'; at 'AT+CFUN?'; at 'AT+CEREG?'
# 预期：+CPIN: READY；+CFUN: 1；+CEREG: 0,1（漫游为 0,5）
```

| 不符时 | 处理 |
|---|---|
| 发现列表为空 | 等 1 分钟重查；仍为空，核对第 2 节的串口数量 |
| 没读到卡号 | 先查 `at 'AT+CPIN?'`：是 `READY` 就等 20 秒重试第 3 步，仍不行让用户在 HiDeck 网页的卡策略里关闭飞行模式 |
| `CPIN` 报错或提示无卡 | SIM 没插好或方向反了。拔下模块，重新插卡后再接回。服务启动以后再换卡不用拔模块，会自动恢复 |
| `CFUN` 为 4 或 0 | 飞行模式没关掉，让用户在 HiDeck 网页的卡策略里关闭 |
| `CEREG` 为 `0,2` 或 `0,3` | 正在搜网或被拒。检查天线，把模块用延长线拉离机箱；`0,3` 时让用户确认卡没有停机、没有机卡绑定 |

**不要打开 HiDeck 里这块模块的“电话”开关**：国内卡打开后会走 HiDeck 自己的 VoLTE，还会改模块的 IMS／MBN／USB 设置，与本服务冲突。

`at` 只显示模块返回的内容，不显示结尾的 `OK`：**写入类指令成功时输出是空行**，出现 `ERROR` 或中文报错才是失败，一律以读回的结果为准。

然后测收短信：让用户用别的手机给这张卡发一条，在 HiDeck 网页能看到。**用 EC20 的，做完 A 的第 2 步再测**，出厂设置下收不到。

### 3.4 写服务配置

```sh
umask 077; cat > "$SXH/service.env" <<ENV
VOICE_WEB_UPSTREAM=http://127.0.0.1:7577
VOICE_WEB_CONFIG_FILE=$HD/config/config.yaml
VOICE_WEB_DEVICE_ID=$DEV
VOICE_WEB_DATA_DIR=$SXH
VOICE_WEB_ADDR=127.0.0.1:7581
VOICE_WEB_ALLOWED_ORIGINS=https://$DOMAIN
ENV
chmod 600 "$SXH/service.env"
```

反代在另一个容器或另一台机器上时，`127.0.0.1:7581` 访问不到：把 `VOICE_WEB_ADDR` 改为 NAS 的内网地址，并用防火墙限制只有反代能访问 7581。

## 4. 模块步骤：A 或 B，只做一个

### A. 移远 EC20（推荐）

需要服务端 0.2.0 及以上。不需要 ADB、声卡工具、驱动文件和路由脚本。

1. **核对型号和固件**（只读）：

   ```sh
   at 'ATI'        # 已验证的结果：Quectel / EC20F / Revision: EC20CEFAGR08A03M4G
   at 'AT+QGMR'    # 已验证的结果：EC20CEFAGR08A03M4G
   ```

   不一致时告诉用户这个型号或固件没有验证过。**不要刷固件**。
2. **短信上报口**（写入，先征得用户同意）：出厂值是 `uart1`，HiDeck 收不到新短信。

   ```sh
   at 'AT+QURCCFG="urcport"'            # 已经是 "usbat" 就跳过下一行
   at 'AT+QURCCFG="urcport","usbat"'    # 预期：空行。保存在模块里，只做一次；回退改回 "uart1"
   at 'AT+QURCCFG="urcport"'            # 预期：+QURCCFG: "urcport","usbat"
   ```

   维护者当初是在 HiDeck 接管模块之前直接从串口写入的，经 HiDeck 写入这一条没有单独验证过。写完请用一条真实短信确认能收到。
3. **确认 VoLTE 和定位**（只读）：

   ```sh
   at 'AT+QCFG="ims"'    # 第二个数字应为 1，表示 VoLTE 就绪
   at 'AT+QGPS?'         # 应为 +QGPS: 0，定位要保持关闭，它和通话声音共用一个串口
   ```

   VoLTE 不是 1 时，先确认卡已开通 VoLTE、信号正常，等几分钟再查；仍不是就停下，不要自行改 MBN 或 IMS。只验证过中国移动卡。
4. **启用串口声音**：

   ```sh
   echo 'VOICE_WEB_AUDIO_MODE=serial' >> "$SXH/service.env"
   ```

   声音口自动识别，换 USB 口或重启后都不用改。

维护者的 EC20 是在已有 QDC507 的机器上加装的，**只插 EC20、从零安装的完整流程还没有单独走过一遍**；遇到与本页不符的地方，请让用户[反馈](https://github.com/callmepopo/Suixinghao/issues)。做完转到第 5 节。

### B. DJI 第一代 4G 模块 QDC507（备选）

> **先告诉用户**：这块模块有自身缺陷，修不了。通话约 1 分钟后，大约每 80 秒对方有 4–8 秒完全听不到你。短信、验证码和短通话不受影响，长时间通话会严重受影响，见[已知问题](../../docs/hardware.md#已知问题通话中对方周期性听不到你)。

**前提**：USB 身份已是 `2c7c:0125`、模块内核 `3.18.44`、已授权 root USB ADB、已开启 USB 声卡（`cat /proc/asound/cards` 有 `Baiwang`）。**这些初次开通步骤风险高，本仓库没有提供自动化方法。缺任何一项就停下告诉用户，不要自行尝试；还没买硬件的，建议改用 EC20。**

1. **补齐 `aplay`／`arecord`**：`command -v aplay arecord`。Unraid 7.x 默认没有，按[硬件说明第 1 步](../../docs/hardware.md#qdc507-的驱动获取与校验)取得，并在开机脚本里、启动服务之前恢复。
2. **ADB**：安装 Linux 版 Android Platform Tools，`adb devices` 应显示一台 `device` 状态的设备；`adb shell id` 应含 `uid=0`；`adb shell uname -r` 应为 `3.18.44`。
3. **模块语音驱动**：按[硬件说明第 3–4 步](../../docs/hardware.md#qdc507-的驱动获取与校验)从 MaVo v0.1.2 取得三个文件，放到 `$SXH/drivers/module-voice/`，然后校验：

   ```sh
   cd "$SXH/drivers/module-voice" && sha256sum -c "$SXH/release/deploy/unraid/module-voice.SHA256SUMS"   # 预期：三行 OK，否则停下
   ```
4. **路由脚本和配置**：

   ```sh
   cd "$SXH/release/deploy/unraid" && cp module-route.sh start-voice-route.sh stop-voice-route.sh module-voice.SHA256SUMS "$SXH/"
   chmod 700 "$SXH"/*.sh
   serial=$(adb devices | awk '$2=="device"{print $1}')     # 必须恰好一行；多于一行时让用户确认是哪一台
   { echo "VOICE_WEB_MODULE_ROUTE=$SXH/module-route.sh"
     echo "VOICE_WEB_AUDIO_DEVICE=hw:CARD=Baiwang,DEV=0"
     echo "VOICE_WEB_ADB=$(command -v adb)"
     echo "VOICE_WEB_ADB_SERIAL=$serial"
     echo "VOICE_WEB_MODULE_ASSETS=$SXH/drivers/module-voice"; } >> "$SXH/service.env"
   ```

   换 USB 口后自动按 ADB serial 查找，不用改配置。
5. 整个运行期内，不要让其他语音工具使用这块模块：停止本服务会关闭模块的 USB 声卡，并写入共享的语音通道。
6. Unraid 6.12 才需要 `bind-dji-at.sh`（默认要求内核 `6.1.126-Unraid`）；7.x 开机即有四个串口，不要运行它。

## 5. 启动服务、HTTPS 和 App

### 5.1 启动并在本机检查

```sh
svc() { VOICE_WEB_DATA_DIR=$SXH bash "$SXH/service.sh" "$1"; }
svc start; sleep 3; svc status                                                    # 预期：running
A=$(sed -n 's/^VOICE_WEB_ADDR=//p' "$SXH/service.env")
curl -s "http://$A/voice-test/health"                                             # 预期：{"ok":true,...,"version":"0.2.0"} 或更高
curl -s -o /dev/null -w '%{http_code}\n' "http://$A/voice-test/app-access/"       # 预期：200
curl -s -o /dev/null -w '%{http_code}\n' "http://$A/voice-test/app-keys"          # 预期：403（未登录被拒绝，说明鉴权生效）
tail -n 20 "$SXH/service.log"
```

EC20 的日志里应有 `串口语音声音口: 1-9:1.1 /dev/ttyUSB5`（数字因机器而异）：

| 日志 | 处理 |
|---|---|
| `声音口暂不可用…没有找到支持串口语音的模块` | 模块没插好，或不是 `2c7c:0125` |
| `找到 2 台可用模块…` | 插了两块 EC20，见[附录](#附录同一台机器插两块模块一般不需要) |
| 完全没有这一行 | 漏了 A 第 4 步，或服务版本低于 0.2.0 |

`health` 正常只说明程序在运行，不代表模块和声音可用。

### 5.2 HTTPS 反代

把 `https://$DOMAIN/voice-test/` **原样**转发到 7581，不要去掉 `/voice-test/`。必须：支持 WebSocket 升级；关闭响应缓冲；读写超时 3600 秒；关闭这一路径的访问日志（查询参数里可能有号码）。

- nginx：用 [nginx.conf.example](examples/nginx.conf.example)。
- Nginx Proxy Manager：新建 Proxy Host，加 Custom Location `/voice-test/`，打开 Websockets，Advanced 填 [npm-location.conf.example](examples/npm-location.conf.example) 的内容。NPM 会自己生成 Host 和协议头，不要重复添加。
- 其他反代按上面四条要求等价配置。

```sh
curl -s "https://$DOMAIN/voice-test/health"                                       # 预期：与本机结果相同
curl -s -o /dev/null -w '%{http_code}\n' "https://$DOMAIN/voice-test/stream"      # 预期：403
```

再让用户用手机流量（关掉 Wi‑Fi）打开 `https://$DOMAIN/voice-test/health`，确认外网可达、证书没有警告。公网端口不是 443 时，`VOICE_WEB_ALLOWED_ORIGINS` 必须带端口。

### 5.3 让用户签发 App Key 并连接（用户本人操作）

1. 用浏览器打开 `https://$DOMAIN/voice-test/app-access/`，用 HiDeck 账号登录，为**每部手机各签发一把** App Key。Key 只显示一次，不要发到对话里。
2. 在随行号 App 的设置里填服务地址 `https://$DOMAIN`（**不要**带 `/voice-test/`）和 App Key，点“连接并验证”。
3. 确认 App 能看到信号和短信列表。

### 5.4 开机自启

**不要在 Unraid 的 `/boot/config/go` 里直接运行 `service.sh start`**：那时硬盘阵列还没挂载，找不到程序。先建一个会等待的脚本：

```sh
mkdir -p /boot/config/plugins/suixinghao
cat > /boot/config/plugins/suixinghao/start.sh <<BOOT
#!/bin/bash
B=$SXH
(
  for i in \$(seq 1 720); do
    if mountpoint -q /mnt/user && test -r "\$B/service.env" && test -x "\$B/voice-web"; then
      VOICE_WEB_DATA_DIR=\$B /bin/bash "\$B/service.sh" start && logger -t suixinghao '电话服务已启动'
      exit 0
    fi
    sleep 5
  done
  logger -t suixinghao '等待 1 小时仍未就绪，未启动电话服务'
) </dev/null >/dev/null 2>&1 &
BOOT
cp -p /boot/config/go /boot/config/go.before-suixinghao
grep -q plugins/suixinghao/start.sh /boot/config/go || echo 'bash /boot/config/plugins/suixinghao/start.sh' >> /boot/config/go
```

只追加，不覆盖已有内容。使用 QDC507 时，恢复 `aplay`／`arecord` 的命令要放在这一行之前。HiDeck 容器在 Docker 页面设为自动启动。

### 其他系统要改的地方

- `SXH`、`HD` 换成该系统的持久化目录；开机自启改用系统自己的方式（systemd、计划任务等），运行 `VOICE_WEB_DATA_DIR=$SXH bash $SXH/service.sh start`，并确保在数据盘挂载、Docker 启动之后。
- `service.sh` 需要 `/var/run` 可写，以及 `flock`、`stat`、`nohup`。
- `option` 驱动没有自动加载时，在开机脚本里先 `modprobe option`。

## 6. 锁屏推送和中继

App 在前台时直接连 NAS，不需要中继。**锁屏来电和短信提醒**要经官方推送中继转给 Apple：

- 中继服务器**在美国**，域名 `sxhpush.jphr.cc`。对外统一经 Cloudflare 接入，用来保护服务器；代价是中国大陆部分线路访问不稳定。
- 中继只转发“有来电／有短信”的通知，**不经过通话声音和短信内容**，也不提供内网穿透。
- 服务端 0.1.14 起已内置中继地址，新部署**不用填写**任何中继 URL 或 Key，也不需要 Apple 开发者账号。

### 6.1 先测 NAS 到中继是否稳定

中国大陆的 NAS **一定要做这一步**。服务每次请求中继最多等 5 秒，超时就可能漏掉这次锁屏来电或短信提醒。

```sh
for i in 1 2 3 4 5 6 7 8 9 10; do curl -s -o /dev/null --max-time 5 -w '%{http_code} %{time_total}\n' https://sxhpush.jphr.cc/push-relay/health; done \
  | awk '{print} $1==200 && $2<3 {ok++} END {print "合格 " ok+0 "/10"}'
```

- **10/10 合格**：直连可用，跳到 6.3。建议晚上高峰时段再测一次。
- **低于 10/10**：不稳定，做 6.2。`000` 表示超时。

参考：2026-12-22 从中国大陆的一台 NAS 不经代理访问，10 次有 3 次超时；此前多地测试中，中国移动线路大多连不上，联通不稳定，电信基本正常。问题出在大陆到 Cloudflare 这一段线路，不是用户装错了，重装服务解决不了。

### 6.2 让服务经代理访问中继

需要用户自己有可用的代理，建议选稳定的美国节点（中继就在美国）。先测代理，把地址换成用户的：

```sh
P=http://代理地址:端口            # 例如路由器或 NAS 上代理软件的 HTTP 端口；也支持 socks5://地址:端口
for i in 1 2 3 4 5 6 7 8 9 10; do curl -s -x "$P" -o /dev/null --max-time 5 -w '%{http_code} %{time_total}\n' https://sxhpush.jphr.cc/push-relay/health; done \
  | awk '{print} $1==200 && $2<3 {ok++} END {print "合格 " ok+0 "/10"}'
```

合格后写进服务配置并重启（先确认没有通话）：

```sh
echo "HTTPS_PROXY=$P" >> "$SXH/service.env"; svc stop; svc start
```

- 只影响这个服务发出的 HTTPS 请求，也就是访问中继；访问 HiDeck、手机连 NAS、通话声音都不走代理。不要设置 `HTTP_PROXY`。
- 也可以在路由器或网关上只把 `sxhpush.jphr.cc` 分流到代理，效果相同，二选一。
- **只在 iPhone 上开代理没有用**：要解决的是 NAS 到中继这一段。
- 代理停了推送就会停，要让代理随 NAS 或路由器自动启动。
- 服务会使用 `HTTPS_PROXY` 已用自动测试确认；维护者自己没有长期这样运行过。
- 用户没有代理时，如实告知：App 打开时电话和短信照常，但锁屏来电和短信提醒可能漏掉。

### 6.3 开通推送（用户本人操作）

1. 打开 `https://$DOMAIN/voice-test/app-access/`，环境选“TestFlight／App Store”，填一个登记昵称，点“申请开通推送”。
2. **10 分钟内**在 App 里进入 设置 → 锁屏推送，核对昵称，点“确认为此 NAS 开通推送”。
3. App 应同时显示“手机推送已登记”和“中继已授权”。授权 90 天有效，NAS 自动续期。

| 现象 | 处理 |
|---|---|
| 提示申请已过期 | 重新申请，10 分钟内确认 |
| 中继暂不可用、请求超时 | 回到 6.1 |
| 签名被拒 | 核对 NAS 时间，误差须在 60 秒内 |
| 日志反复出现 `incomplete relay route` | 有手机登记了推送但没有完成授权。让那部手机完成第 2 步，或在 App 里断开连接 |

更多状态见[自动推送说明](../../docs/automatic-push.md)。

## 7. 验收

逐项完成并向用户报告结果。没做的写“未验证”，不要写“通过”。打电话前先征得用户同意。

| # | 检查 | 谁做 | 通过标准 |
|---|---|---|---|
| 1 | 本机和外网 `health` | AI | 都返回 `ok:true`，版本一致 |
| 2 | 模块注册 | AI | `CPIN: READY`、`CEREG: 0,1` 或 `0,5` |
| 3 | 收发短信 | 用户 | 别的手机发来能看到；从 App 发出对方能收到 |
| 4 | App 拨出 | 用户 | 接通后双方都能听清，没有持续噪音，说满 2 分钟 |
| 5 | App 接听（App 在前台） | 用户 | 能接通，双方都能听清 |
| 6 | 锁屏来电 | 用户 | 锁屏等 1 分钟后拨入，手机响铃、接听后有声音 |
| 7 | 锁屏短信提醒 | 用户 | 锁屏时收到通知 |
| 8 | 重启恢复 | 用户同意后 | NAS 重启后不手动操作，第 1、2、4 项仍通过 |

QDC507 在第 4 项约 1 分钟后出现几秒对方听不到，是已知缺陷，不是部署错误。通话异常时先看 `$SXH/service.log`，对照[故障判断](../../docs/operations.md#故障判断)。

最后给用户一份交付说明：安装目录、服务地址、HiDeck 账号密码在哪个文件、怎么停止和启动、升级时要注意什么（HiDeck 只用本手册固定的版本，不能自行升级）、哪些验收项没做。

## 信号不好时：锁定小区（可选）

**默认不要做。** 只有第 7 节已经通过、但通话经常断续或杂音大，而且查到信号质量差时才考虑。它让模块只使用指定的一个基站小区，避免在好坏两个小区之间来回跳。

1. **先做不改设置的办法**：把模块用 USB 延长线拉离机箱，挪到窗边，检查天线是否插紧。
2. **看信号质量**（只读）。主要看 SINR（干净程度），不是信号格数；隔几分钟查一次，至少查 5 次，记下每次用的是哪个小区：

   ```sh
   at 'AT+QENG="servingcell"'
   # 例：+QENG: "servingcell","NOCONN","LTE","TDD",460,00,<小区ID>,<PCI>,<频点>,<频段>,5,5,<TAC>,<RSRP>,<RSRQ>,<RSSI>,<SINR>,...
   at 'AT+QCSQ'
   # 例：+QCSQ: "LTE",<RSSI>,<RSRP>,<数值>,<RSRQ>    SINR(dB) = 数值 ÷ 5 − 20，例如 165 就是 13
   ```

   App 设置里也能看到信号质量和频段。大致判断：SINR 10 以上良好；0–10 一般；低于 0 时通话容易断续。
3. **判断锁定有没有用**：只有模块在几个小区之间变动、其中一个**明显更好**（SINR 高 5 dB 以上，并且多次都是）时才值得锁。一直只有一个小区，或每个都差，锁定没有帮助。
4. **锁定**（写入，先征得用户同意，并确认没有通话）。频点和 PCI 必须用上一步在**这块模块上**查到的值，不能抄别人的：

   ```sh
   at 'AT+QNWLOCK="common/4g"'                      # 记下原值；末尾是 0 表示未锁定
   at 'AT+QNWLOCK="common/4g",1,<频点>,<PCI>'        # 预期：空行
   at 'AT+QNWLOCK="common/4g"'                      # 预期：末尾是 1,<频点>,<PCI>
   sleep 60; at 'AT+CEREG?'; at 'AT+QCFG="ims"'     # 预期：0,1 或 0,5；ims 第二个数字仍为 1
   ```

   90 秒内没有注册上，或打不了电话，立即解除。
5. **解除**：`at 'AT+QNWLOCK="common/4g",0'`，再读回确认末尾是 `0`。

必须告诉用户：

- 锁定后模块不会再找其他 4G 小区。这个基站检修、停用，或把 NAS 搬到别处，就会**完全没有信号**，要先解除锁定。
- **锁定不保证一直有效**：模块重启、断电或 NAS 重启后可能丢失，包括换 SIM 卡时的自动重启。丢了不影响正常使用，只是回到自动选小区；需要时重新查询、重新锁定。
- 只在维护者的一块 EC20（`EC20CEFAGR08A03M4G`）和一块 QDC507 上用过，都是中国移动 4G。维护者那里，EC20 锁定后 SINR 从约 5 升到 15；QDC507 未锁定时会跳到另一个 SINR 中位约 2 的小区，锁定的小区中位约 14。返回 `ERROR` 就是不支持，不要尝试改频段或刷固件。

## 配置唯一入口

以 `examples/service.env.example` 定义的名字为准，完成值仅维护在宿主 `service.env`。`service.sh` 默认读取 `$VOICE_WEB_DATA_DIR/service.env`；自定义位置用 `VOICE_WEB_ENV_FILE` 指定，启动/停止/状态必须使用同一位置。文件为 shell assignments，脚本会 source，须 root 拥有且不允许普通用户写入。

| 配置 | 默认或示例 | 说明 |
|---|---|---|
| `VOICE_WEB_UPSTREAM` | `http://127.0.0.1:7577` | HiDeck 服务 |
| `VOICE_WEB_CONFIG_FILE` | `/mnt/user/appdata/hideck/config/config.yaml` | 后台短期凭据适配用配置，仅宿主可读 |
| `VOICE_WEB_DEVICE_ID` | `eth1` | HiDeck 实际设备 ID；按发现结果调整 |
| `VOICE_WEB_DATA_DIR` | `/mnt/user/appdata/suixinghao` | 自有运行数据 |
| `VOICE_WEB_RECORDINGS_MAX_GB` | `1` | 可选；通话录音总量上限（GB，1–1000 的整数），超出后删最旧的；写错按 1 处理。每分钟通话约占 4 MB |
| `HTTPS_PROXY` | 不设置 | 可选；服务访问推送中继时使用的代理，格式 `http://地址:端口`，见 [6.2](#62-让服务经代理访问中继)。不影响 HiDeck、手机连接和通话声音 |
| `VOICE_WEB_MODULE_ROUTE` | `$DATA_DIR/module-route.sh` | 仅 QDC507。服务执行 `start/stop` 的路由入口 |
| `VOICE_WEB_AUDIO_DEVICE` | `hw:CARD=Baiwang,DEV=0` | 仅 QDC507。宿主 ALSA 设备 |
| `VOICE_WEB_AUDIO_MODE` | `alsa` | 通话声音通道：**EC20 填 `serial`**（模块串口语音），QDC507 用默认的 `alsa`（模块 USB 声卡）。`serial` 时不用 ALSA、ADB 与路由脚本 |
| `VOICE_WEB_SERIAL_INTERFACE` | 自动识别 | 仅 `serial`。不填或填 `auto`：每通电话查找唯一一块 EC20（跳过 QDC507），换 USB 口不用改。同时插两块以上 EC20 时须指定，如 `1-10:1.1`（1-10 口的 USB 接口 1）；指定后换口要跟着改 |
| `VOICE_WEB_SIM_RECOVERY` | 开启 | 可选；0.2.0 起，空闲时连续约 45 秒读不到 SIM 卡会自动重启模块（约 30 秒），并自动关闭新卡默认的飞行模式。填 `off` 关闭 |
| `VOICE_WEB_INSTANCE` | `suixinghao` | 守护进程名，决定 `/var/run/<名>-supervisor.pid/.lock`；同机跑第二份服务时必须不同 |
| `VOICE_WEB_ADDR` | `127.0.0.1:7581` | 服务监听 |
| `VOICE_WEB_ALLOWED_ORIGINS` | `https://voice.example.org` | 浏览器合法来源，多个用逗号分隔 |
| `VOICE_WEB_BINARY` | `$DATA_DIR/voice-web` | 守护启动的二进制 |
| `VOICE_WEB_ADB` | `/usr/bin/adb` | 仅 QDC507。实际 ADB 路径 |
| `VOICE_WEB_ADB_SERIAL` | 必填，无默认 | 仅 QDC507。USB ADB 目标；不上传值 |
| `VOICE_WEB_MODULE_USB_ID` | `2c7c:0125` | 仅 QDC507。模块 USB 身份（厂商:产品），未转换的设备须明确改为实际值 |
| `VOICE_WEB_MODULE_USB_DEVICE` | 不再需要 | 旧配置项；USB 口改为自动查找，保留不影响运行，与实际插口不同时只打印提示 |
| `VOICE_WEB_MODULE_ASSETS` | `$DATA_DIR/drivers/module-voice` | 仅 QDC507。核验后的三个模块资源 |

自有数据文件默认跟随 DATA_DIR，可独立覆盖 `VOICE_WEB_APP_KEYS_FILE`、`VOICE_WEB_RECORDING_FILE`、`VOICE_WEB_CONNECTION_HISTORY_FILE`、`VOICE_WEB_VOIP_TOKENS_FILE`、`VOICE_WEB_SMS_PUSH_TOKENS_FILE`、`VOICE_WEB_SMS_CURSOR_FILE`。APNs 自签构建配置见 `examples/apns-self-build.env.example`，所有私钥示例值为空。

## 运行与回退

`service.sh status` 查看守护；`stop` 优雅停止并等待最多 90 秒；`start` 启动，服务退出约 5 秒后恢复。不要直接 kill 子进程，否则守护会再次拉起。日志在服务运行间隙超过 5 MiB 时轮转，不是运行中硬上限。

升级前确认电话 idle，备份二进制、脚本和配置；停止 → 替换二进制/脚本 → 启动 → 核对版本、鉴权和 idle。失败按相同顺序恢复旧二进制和脚本，保留 Key、短信、令牌与历史数据，避免整库回退。QDC507 的路由恢复不改变 USB/IMS/APN，不刷机；不匹配内核、无 root ADB 或缺资源时拒绝启动声音。

更完整的日常维护与验收见 [运行说明](../../docs/operations.md) 和 [需求与验收](../../docs/requirements.md)。

## 推送中继的其他配置

新部署照第 6 节做即可，**不需要看本节**。

- **地址**：内置 Production `https://sxhpush.jphr.cc/push-relay/v1/push`，用于 App Store 和 TestFlight；开发包用 Sandbox `https://sxhpush.jphr.cc/sandbox/push-relay/v1/push`。示例里的 `relay.example.org` 只说明格式，不能连接。
- **优先级**：显式环境配置 → 旧通用配置 → 已保存自动授权的原地址 → 内置默认。只填手工 Key 而缺 URL 时不会借用默认入口，推送不可用。
- **已有部署升级**：已注册的中继域名和原授权继续有效，不自动迁移；手工凭据也可以继续用。要把已有自动授权换到新地址，须确认两个地址是同一官方中继、电话空闲并备份后，同时修改该环境的 URL 配置与私有 relay-auto 状态里的 endpoint，保留 seed、credential、grant_id 和期限。
- **自定义中继或服务 0.1.13 及更早**：在 `service.env` 填 `VOICE_WEB_PUSH_RELAY_URL_PRODUCTION`，见 [relay-client.env.example](examples/relay-client.env.example)。
- **自行签名的 App**：不能使用官方中继，需自己的 Apple 推送密钥，见 [apns-self-build.env.example](examples/apns-self-build.env.example)。
- 发布者如何运行中继见[推送中继](../../docs/push-relay.md)。

## 附录：同一台机器插两块模块（一般不需要）

正常使用只插一块模块，**可以跳过本节**。只有想让两张卡同时在线（例如新旧模块过渡、对比测试）时才需要。

一份服务只驱动一块模块。HiDeck 管着多块时，每块各起一份服务：独立的 `VOICE_WEB_DATA_DIR`、`VOICE_WEB_ADDR`、`VOICE_WEB_INSTANCE`，`VOICE_WEB_DEVICE_ID` 填各自的设备 ID，`service.sh` 也从各自目录启动，HTTPS 也要各有一个地址。App 同一时间只连其中一份，切换要改服务地址。App 经某份服务看到的设备列表、短信联系人和发短信都只限它那块模块：别的模块的联系人不显示（卡已不在任何设备里的旧短信照常显示），推送也只提醒本模块的新短信。

- 一块 EC20 加一块 QDC507：EC20 的声音口仍能自动识别，会跳过 QDC507。
- 两块 EC20：自动识别不会猜，每份服务都要用 `VOICE_WEB_SERIAL_INTERFACE` 指定自己的 USB 接口，换口后要改。
- 新模块的 ID 要按字母顺序排在原模块之后（例如原模块 `eth1`，新模块用 `quectel-ec20` 而不是 `ec20`）：HiDeck 按 ID 排序返回设备列表，0.2.0 之前的服务不按设备过滤，它连着的 App 新建短信默认用列表第一台。
