# TaskbarTelemetry 使用与配置手册

一个只占 Windows 任务栏空间的轻量实时监控工具。默认每秒刷新，不创建桌面悬浮窗。

## 显示内容

悬停提示保留 CPU / GPU 读数、内存、网卡和额度来源，最长行按 CPU 型号行的宽度控制。正常状态的 `OK`、底层标识和重复刷新说明不再占行；未连接的 Kimi、关闭的通知隐藏，异常和旧数据仍有明确提示。

首版适配 1 / 2 块 NVIDIA 显卡；没有 NVIDIA 也能运行，其余指标不受影响。单卡采用更短的紧凑布局，双卡保留原有宽度。

![单卡与双卡布局](screenshots/layout-overview.png)

| 模式 | 左列（上 / 下） | 中列（上 / 下） | 右列（上 / 下） |
|---|---|---|---|
| 双卡 | 上传＋下载 / AI 剩余＋重置倒计时 | GPU0 / GPU1 | 内存 / CPU 占用＋温度 |
| 单卡 | 上传 / 下载 | CPU＋频率 / GPU＋显存 | 内存 / AI 剩余 |

双卡宽度为 520，分列 200 / 202 / 118。单卡总宽 476，分列 140 / 216 / 120。配置中的 `ui.width` 是双卡参考宽度，单卡按 476/520 比例缩短。

- 单卡只显示普通字体 `CPU` / `GPU`，两者左对齐，不加显卡编号；中间显示频率，如 `3.8 GHz`。频率 / 显存的数值和单位分开定位，GHz / GB 单位均左对齐，使 G 位于同一竖线；名称与数值槽之间最多留 2 个参考像素。双卡显示 GPU0 / GPU1（或配置的别名），CPU 占用与温度移到右下，不显示 CPU 型号，完整型号保留在悬停提示中。
- 单卡频率来自现有 LibreHardwareMonitor 0.9.6 的核心 Clock 传感器，显示库报告的各核心最高值；不是平均有效频率，也不保证与任务管理器口径一致。排除总线、平均与 Effective 时钟；不会自行用 WMI 标称频率补值。缺少硬件库 / 可用核心传感器 / 权限，或 Store 构建时显示 `-- GHz`，详情在悬停中。上游传感器有自己的硬件回退策略，不能将此显示声明为独立验证过的实时有效频率。
- NVIDIA 数量依据 NVML 返回的真实 UUID / PCI 身份，核显、虚拟显示器和采集失败占位不计入。温度缺失不改变布局；枚举暂时失败时保留已知身份并清空读数。超过两块只显示排序后的前两块。
- 双卡显存的 GB 单位上下对齐，两行温度按 °C 右对齐。GPU 占用率在任务栏最多显示 99%，悬停提示保留实际值。CPU / GPU 的占用率和温度在单卡模式上下对齐。
- 双卡布局中的 CPU 占用与温度和上方内存行共用左、右边界，中间保留间距。左下额度名称与网速左端对齐，倒计时与下载单位右端对齐；超过一天显示“天、时”，一天以内显示“时、分”。
- 网速箭头紧贴数值，数值与单位在固定宽度内对齐。默认显示 Mb / Gb / Tb（比特/秒），与测速网页使用相同的十进制单位。设置 `network.rateUnit=bytes` 后显示 MB / GB / TB（字节/秒）。两种模式都按 1000 进位。网速是所选网卡每秒采样的实时流量。显存 GB 仍是 GiB 的紧凑标记，悬停提供精确值。
- 网速数字不补前导零，例如 `0.16 Mb`、`1.16 Mb`、`12.16 Mb`。数值保持右对齐，箭头紧贴数字，单位和分隔线位置不随位数变化。
- CPU 与内存占用使用 Windows 接口；NVIDIA 显存、占用及温度通过驱动 NVML 读取。CPU 温度使用可选 LibreHardwareMonitor 后端。
- 额度只表示套餐窗口的剩余百分比，不是会话 token 数、API 限速、账单或钱包余额。

## 直接运行

使用 `run.ps1` 构建 / 启动时，固定运行入口位于：

```text
最新版\TaskbarTelemetry.exe
```

如果 TrafficMonitor 仍在运行，请先退出它。两个程序默认都会占用系统托盘左侧的同一区域，同时运行会互相覆盖。需要临时并排测试时，可修改 `TaskbarTelemetry.ini` 的 `ui.horizontalOffset`。

监控窗口使用与 TrafficMonitor 相同的正常模式：作为 `Shell_TrayWnd` 的子窗口嵌入任务栏，而不是桌面级置顶悬浮窗。它不会出现在 Alt+Tab 或任务栏应用列表中。右键监控区域可以：

- 刷新任务栏位置；
- 打开配置文件；
- 配置、停用手机通知并查看隐私政策；
- 启用或关闭当前用户的开机启动；
- 退出程序。

### 在本机分别查看单卡 / 双卡

先退出已有实例，再以 `TaskbarTelemetry.exe --preview-layouts` 启动本地程序，并由用户确认 UAC。
预览从单卡开始，每 20 秒切换到另一种布局；悬停或打开菜单时暂停。
右键“布局预览”可固定单 GPU、固定双 GPU，或恢复按实际设备自动布局。

预览使用真实采集数据，只在显示层筛选前一张 / 前两张 NVIDIA 设备，不禁用系统显卡，不伪造不存在的设备。
只有检测到至少两张真实显卡才自动交替；少于两张时不会伪装双卡验证通过。
本次预览进程的通知功能关闭，不修改保存的配置或授权；退出后不带参数重开恢复正常模式。

## 构建与测试

要求 Windows 10/11 x64 和 .NET Framework 4.8。项目不要求 Visual Studio 或 .NET SDK，使用系统自带的 .NET Framework C# 编译器。

```powershell
Set-Location .\TaskbarTelemetry
.\build.ps1 -OutputDirectory .\最新版
.\test.ps1
.\run.ps1
```

`build.ps1` 会从 LibreHardwareMonitor 官方 GitHub release 下载固定版本的依赖，并校验固定 SHA-256。只发布 CPU 路径所需的 5 个 DLL，运行目录约 1.7 MiB；测试探针单独放在 `test-artifacts`，不会混入正式目录。

仅检查网速格式和固定排版时，可在已允许执行脚本的环境中运行下面的离线检查。它使用演示数据，不启动采集、账户请求、通知或真实任务栏窗口；遇到系统拦截应停止，不修改安全策略绕过。

```powershell
.\tests\Test-NetworkDisplay.ps1 -Executable .\最新版\TaskbarTelemetry.exe -OutputDirectory .\test-artifacts\network-display
```

## Microsoft Store / MSIX

商店版继续使用相同的 WinForms 程序，但把配置、同意、加密密钥和通知状态保存到当前应用包隔离的 `LocalState\TaskbarTelemetry`，并用 MSIX `startupTask` 接入 Windows“启动应用”设置。商店包本身保持 `asInvoker`，不安装驱动或服务。为避免第三方驱动依赖，Microsoft Store 构建会排除 CPU 温度后端及其库；CPU 占用、NVIDIA GPU 温度和其他核心指标不受影响。

生成结构验证用的预览包：

```powershell
./build-store.ps1 -Preview
```

预览包使用占位身份，只用于 MakeAppx 结构验证，不能上传商店。保留应用名称后，从 Partner Center 的 Product identity 页面复制三个身份字段，把 `store/store-identity.example.json` 另存为被忽略的 `store/store-identity.json` 并原样填写，然后运行：

```powershell
./build-store.ps1
```

最终未签名 MSIX 位于 `artifacts/store`；Microsoft Store 会在认证通过后为包签名。商店文案、认证备注、隐私政策、截图和逐项清单均在 `store` 目录。

## CPU 温度（仅非商店自编译版）

本节不适用于 Microsoft Store 版；商店包不包含、推荐或依赖 LibreHardwareMonitor/PawnIO。非商店自编译版可选用 LibreHardwareMonitor 0.9.6；许多 CPU 无法通过标准 WMI 提供封装温度，因此可能需要低层传感器后端。非商店版：

- 不包含 WinRing0；
- 不包含或静默安装任何 `.sys` 驱动；
- 本地版主程序清单为 `requireAdministrator`，双击 EXE 时由 Windows 自动弹出 UAC；商店版仍为 `asInvoker`；
- 如果 PawnIO 未安装、权限不足或传感器不可读，CPU 温度显示 `--°C`，鼠标提示会显示具体原因。

若确实需要 CPU 温度，只安装 [PawnIO 官网](https://pawnio.eu/)“Download Now”提供的官方签名版：

1. 先退出 TaskbarTelemetry 和其他硬件监控程序；
2. 运行下载的 `PawnIO_setup.exe`，接受 UAC；
3. 保持默认的 **Official edition**，不要选择面向开发者的未签名 **Unrestricted edition**；
4. 安装器要求重启时再重启，然后重新运行 TaskbarTelemetry。

PawnIO 的默认设备权限仅开放给系统和管理员。本地版 TaskbarTelemetry 会在双击时请求管理员权限，不再需要右键选择“以管理员身份运行”；Microsoft Store 版仍保持 `asInvoker`，且不包含 CPU 温度后端。不要为此降低驱动设备权限、启用 Windows 测试签名模式、关闭 Defender 或添加排除项。安装内核驱动属于系统级变更，本项目不会代替用户执行。

相关上游：[LibreHardwareMonitor](https://github.com/LibreHardwareMonitor/LibreHardwareMonitor) 与 [v0.9.6 release](https://github.com/LibreHardwareMonitor/LibreHardwareMonitor/releases/tag/v0.9.6)。

## Codex 额度模式与隐私边界

在 `[codex]` 中选择一种模式：

| 模式 | 行为 |
| --- | --- |
| `local` | 只读扫描最近 Codex 会话 JSONL 尾部的事件行，从 `rate_limits` 快照中保留额度数字。 |
| `appserver` | 仅使用 OpenAI 文档化的 Codex app-server 协议；失败时不会读取本地会话。自动定位原生 Codex CLI，也可将 `command` 设为其完整 EXE 路径。 |
| `auto`（默认） | 每分钟通过 app-server 主动查询，同时扫描本地事件；同一额度窗口有更新的本地快照就即时显示，主动通道失败仍保留其原因。 |
| `off` | 完全关闭 Codex 额度采集。 |

本地模式的准确边界：

- 会枚举 `CODEX_HOME\sessions` 与 `CODEX_HOME\archived_sessions`，最多检查最近 20 个 JSONL 文件，每个最多扫描尾部 4 MiB；
- 扫描过程中会临时读到这些事件行，但只解析带有额度字段的 `event_msg/token_count`；当快照含额度 ID 时，只选通用 `codex` 额度并跳过 GPT-5.3-Codex-Spark 等模型专属额度，内存缓存只保存 plan 类型、百分比、窗口时长和重置时间；
- 不打开 `auth.json`，不读取或保存 access token，不上传会话内容；
- 本地 JSONL 是 Codex 的内部缓存格式，可能随版本变化；它是最近观察到的快照，不是实时权威查询。重置时间已经过去的窗口会被丢弃并显示 `--%`。

app-server 模式下，认证和联网由官方 Codex 子进程负责；TaskbarTelemetry 不读取凭据，但会短暂接收协议响应中的账户元数据，最终只保留 plan 类型和额度字段。官方协议说明见 [Codex App Server 文档](https://learn.chatgpt.com/docs/app-server)。

界面中的“剩余”由通用 Codex 额度窗口的 `usedPercent` 计算为 `100 - usedPercent`。程序仍兼容协议中的其他窗口及旧版未标注额度 ID 的快照，但任务栏、鼠标提示和额度通知只使用通用额度，不使用 GPT-5.3-Codex-Spark 的独立额度。当前源码将 `codex.refreshSeconds` 用于联网查询（默认 60 秒，范围 60–240 秒），`codex.localRefreshSeconds` 独立控制本地扫描（默认 1 秒，范围 1–60 秒）。旧配置中的 `refreshSeconds=1` 在读取时提升到 60 秒，不产生每秒一次网络请求；文件本身不自动改写。硬件和界面仍每秒刷新。

默认 `command=codex` 会查找 PATH 中的原生 EXE、当前用户的官方桌面版安装目录及 npm 安装中的原生 CLI，不通过 shell 执行 `.cmd` / `.ps1`，也不启动 WindowsApps GUI 别名。明确填写的 EXE 路径无效时会报错，不静默换成另一个安装；系统阻止启动时同样不会切换程序绕过。若设置 `codex.home`，主动查询和本地扫描均使用该目录，认证仍由官方子进程负责。

## 多来源额度与 Gemini / Kimi

- Codex 与检测到的 Gemini / Antigravity 每 5 秒原位轮换，悬停暂停，离开后继续。
- Gemini 显示 Antigravity 中 Gemini 模型组的**周额度**与周重置倒计时。后台每 60 秒查询本机 `RetrieveUserQuotaSummary` 接口，只接受明确标记为 `window=weekly` 的 Gemini 分组，不使用 5 小时窗口代替。缺少周数据时显示不可用；服务端没有返回重置时间时保持未知。
- Antigravity 同组 Gemini 模型可能共享额度，各推理档位不一定有独立份额。模型与重置时间以服务端响应为准，不因模型名称含 High / XHigh 就另造一份百分比。参见 [官方模型额度说明](https://antigravity.google/docs/cli/commands/usage/)。
- 请打开并登录 Antigravity。程序从当前用户的 `.gemini/antigravity/daemon/hub_*.json` 发现运行中的本机服务，验证进程路径后发起只读状态查询。连接令牌只在内存中用于该本机请求，响应仅保留模型名、额度与重置时间。TLS 自签名证书例外仅作用于该回环请求。
- 尚未读到有效数据时显示 `--%` 与 `--`。读到的是 Antigravity 的模型额度，来源在悬停提示中标明。
- 已连接来源短暂失败后保留位置，旧值显示“·”并在提示中注明过期。最后一次有效数据满 5 分钟或窗口已重置后显示 `--%`。
- 提示列出各来源的窗口、重置和更新时间。重新读同一条缓存不会延长其有效期。关闭重启不会把超过五分钟的旧缓存当成新连接。
- Codex 主动查询之间保留一个查询周期加 15 秒宽限，避免正常的 60 秒轮询被误标成过期；每次成功返回，即使百分比不变，也更新真实采集时间。失败后仍受 5 分钟上限约束，不用重新读取日志伪造新时间。Kimi 发现工作在独立线程，每 60 秒检查，不阻塞每秒硬件采集。通知仍然**只处理 Codex**。

**当前 Kimi 实现停留在只读来源验证关卡。** 本机可检测到 Kimi 桌面安装，但没有已验证的账户套餐额度接口；检测到客户端不等于取得额度，因此运行时不会凭空显示 Kimi 数值。没有额外登录、安装或强制连接步骤，也不读取 Cookie、OAuth 凭据、聊天内容或钱包数据。

官方 Kimi Code CLI 文档描述了本地 `GET /api/v1/oauth/usage`，但该服务与 Kimi 桌面版不是同一个接口，需要本地服务身份和 bearer 授权。当前版本**未接通该接口**，也不猜测服务注册文件或令牌字段。未来接通后必须以真实响应与账户界面对照验收，不能把轮换场景测试称为 Kimi 实测通过。参考：[官方服务 API](https://www.kimi.com/code/docs/kimi-code-cli/reference/server-api.html)。

## 手机额度通知（Server酱³ / 微信）

工具支持 [Server酱³](https://sc3.ft07.com/sendkey) 和 Server酱 Turbo，按 SendKey 自动选择官方接口。Server酱³ 的 `sctp数字t密钥` 发送到 `https://数字.push.ft07.com/send/完整SendKey.send`，使用独立 App 接收；Turbo 的 `SCT` 密钥发送到 `https://sctapi.ftqq.com/完整SendKey.send`，使用微信等已配置通道接收。两个版本的密钥不通用，接收方式见 [官方说明](https://sct.ftqq.com/docs/getting-started/sendkey/)。当前配置在首次看到额度时只建立基线；之后每跨过 10%、20%……100% 档位推送一条。一次快照跨过多个档位时会合并为一条，额度窗口重置后自动重新布防。

通知默认关闭。推荐直接在应用中配置：

1. 在 [Server酱³ SendKey 页面](https://sc3.ft07.com/sendkey) 复制以 `sctp` 开头的完整密钥，并安装、登录对应的手机 App；也可继续使用 Turbo 的 `SCT` 密钥；
2. 右键任务栏监控区域，选择“通知与隐私设置...”，阅读发送内容和第三方服务说明；
3. 粘贴 SendKey、主动勾选同意并保存，然后退出并重新打开 TaskbarTelemetry；
4. 右键选择“发送通知测试消息”；弹窗会确认已排队，接口发送结果会显示在鼠标悬停状态中。接口成功表示服务已接收，不保证手机已经显示通知。

未打包开发版也可运行旧兼容脚本 `./configure-serverchan.ps1` 保存固定名称的用户环境变量，但仍应通过应用内设置明确启用通知。Microsoft Store 版不会读取或修改这个旧环境变量。

SendKey 不会写入 INI 或日志；应用使用 Windows 当前用户数据保护（DPAPI）加密后保存。额度通知只发送已用/剩余百分比、窗口时长和重置时间，不发送会话正文。未打包版状态保存在 `%LOCALAPPDATA%\TaskbarTelemetry`；商店版状态保存在该包隔离的 `LocalState\TaskbarTelemetry`。

默认 `notification.dailyRequestLimit=5` 是应用的本地每日请求上限，测试消息和重试也会计数；它不代表 Server酱³ 套餐的剩余额度。达到本地上限后，当天后续档位只记录、不请求，第二天遇到新档位时恢复发送。完整 0%–100% 窗口有 10 个档位；可根据自己账户的套餐调整，`0` 表示不做本地限制，服务端限制仍然有效。

## 配置

未打包版编辑与 EXE 同目录的 `TaskbarTelemetry.ini`；MSIX 商店版首次运行会把模板复制到 `%LOCALAPPDATA%\Packages\<PackageFamilyName>\LocalState\TaskbarTelemetry\TaskbarTelemetry.ini`，右键“打开配置文件”会直接打开正确副本。修改后重启程序：

- `monitor.refreshMilliseconds`：系统/GPU/UI 刷新间隔，当前为 1000 ms；
- `ui.width`：双卡物理像素宽度，v1.0.1 默认 520；单卡 476。默认 `ui.scaleWidthWithDpi=false`。显式设置 `true` 才按 96-DPI 基准放大宽度；150% 下 520 会变为 780。v1.0.0 用户将此项改为 `false` 后可恢复旧版原有的 528 / 476 紧凑宽度；v1.0.1 另将双卡收窄 8 像素并保留中列分隔线留白。升级时建议采用新默认配置，而非整体复制旧 INI；
- `ui.horizontalOffset`、`ui.verticalOffset`：位置微调；
- `ui.fontFamily`、`ui.fontSize`、`ui.foreground`、`ui.background`：字体与颜色；
- `network.interfaceId`：留空自动汇总，填写网卡 ID 可固定；
- `network.rateUnit`：默认 `bits`，显示 Mb/s。改为 `bytes` 并重启应用后显示 MB/s（1 MB = 1,000,000 字节），界面使用紧凑标记 `MB`；
- `cpu.alias`：留空时通过 Windows WMI 自动识别并缩短 CPU 型号，也可填写同样满足 2+1+7 规则的标签手动覆盖；
- `gpu.alias0`、`gpu.alias1`：两张卡的短标签，当前为 GPU0/GPU1；
- `temperature.enabled`、`temperature.libreHardwareMonitorLibrary`：非商店版 CPU 温度开关与库路径；商店构建强制关闭；
- `codex.mode`、`codex.command`、`codex.home`：Codex 采集方式与安装位置；`codex.refreshSeconds=60` 为主动查询周期，`codex.localRefreshSeconds=1` 为本地扫描周期。
- `notification.enabled`：是否启用 Server酱手机通知；
- `notification.thresholdPercent`：提醒步长，当前为每消耗 10%；
- `notification.dailyRequestLimit`：本地每日最多请求数，默认 5，`0` 表示不作本地限制；

配置修改后需要重启。状态与失败原因可通过鼠标悬停查看。

## 安全设计

- 代码从零实现，没有复制 TrafficMonitor 或 token-monitor 的源码。
- 发布目录不包含 `.sys`、WinRing0、服务安装器或 Defender 排除操作；本地版只通过标准应用清单请求管理员权限，商店版保持 `asInvoker`。
- NVML 只从 `%WINDIR%\System32\nvml.dll` 的绝对路径加载，避免 DLL 搜索路径劫持。
- 程序只写入当前用户的配置、同意、加密密钥和通知状态；商店版全部位于包隔离的 LocalState，未打包版位于 `%LOCALAPPDATA%\TaskbarTelemetry`。开机启动只在用户主动选择时配置。
- Server酱 SendKey 使用 DPAPI 当前用户范围加密，不进入仓库、发布目录或日志；HTTP 端点固定为 Server酱官方 HTTPS 地址，并禁用自动重定向。
- 通知默认关闭；商店版只有在应用内明确同意后才启用，并提供立即停用、撤销同意、删除 SendKey 与本地通知状态的入口。
- 本地自编译 EXE 默认没有商业代码签名证书。无签名本身可能降低 SmartScreen 声誉，但它和包含已知脆弱驱动是两类问题；正式公开发布时建议使用可信证书签名并发布哈希。

## 开源交付与验收

运行 `./package-release.ps1`：先构建和测试，再用明确的文件清单生成源码 ZIP、运行包 ZIP 和 SHA-256 清单。只打包默认配置、源码、构建脚本、许可、兼容性文档及演示截图；不包含本机运行状态、密钥、用户路径、Git 历史或开发产物。

兼容边界与尚未完成的真实环境验收见 [兼容性说明](COMPATIBILITY.md) 和 [验收记录](VALIDATION.md)。便携发布包由 `package-portable.ps1 -Version 1.0.5 -AcknowledgeIncompleteDesktopValidation` 从干净 Git 提交构建，并验证依赖哈希、默认配置和 ZIP 完整性。独立网速与排版检查在 CI 中执行，结果以相应提交的 Actions 记录为准。

## 许可证

TaskbarTelemetry 使用 MIT License。第三方依赖与许可证说明见 `THIRD_PARTY_NOTICES.md`。
