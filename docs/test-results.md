# Pocket Lab v0.1 实际测试报告

日期：2026-12-11。**软件原型已运行于真实 iPhone + StickS3，冻结契约中的核心真机验收 H01、H02、H03 均有实际通过证据。** 用户授权后已备份并只写app0，没有改分区。下文区分用户现场观察、自动日志与附加未实测项，不把模拟结果或编译成功当成真实BLE结果。

## 已实现且实际测试通过

| 项目 | 命令（从 PocketLab/ 运行） | 实际退出状态 / 证据 |
|---|---|---|
| 冻结契约与原项目保护 A01/A02 | `python3 scripts/verify-fingerprints.py` | 0，11个冻结文件 + 26个既有文件全部匹配；[日志](evidence/fingerprint-verification.log)、[原文件指纹](evidence/baseline.sha256)、[冻结指纹](../specs/FROZEN.sha256) |
| Swift通信核心 T01–T14、Swift侧T15 | `CLANG_MODULE_CACHE_PATH=/tmp/pocketlab-clang-cache swift test --package-path packages/LabCore --scratch-path /tmp/pocketlab-core-build --cache-path /tmp/pocketlab-swiftpm-cache --disable-sandbox` | 0，22项XCTest、0失败；[最终日志](evidence/core-tests-final.log)、[阶段B逐项映射](evidence/stage-b.md) |
| 可操作SwiftUI流程与失败显示 | `xcodebuild -project ios/PocketLab.xcodeproj -scheme PocketLab -destination 'platform=iOS Simulator,name=iPhone 17 Pro' -derivedDataPath ios/.derivedData -parallel-testing-enabled NO test` | 0，最终2项UI测试、0失败；[最终UI日志](evidence/ios-ui-tests-final.log)，模拟器中的真实点击与断言，非硬件测试 |
| 真实BLE代码的iOS构建 | `xcodebuild -project ios/PocketLab.xcodeproj -scheme PocketLab -destination 'generic/platform=iOS' -derivedDataPath ios/.deviceDerivedData CODE_SIGNING_ALLOWED=NO build` | 0，BUILD SUCCEEDED；[最终交付构建](evidence/ios-device-build-delivery.log)、[真实传输说明](evidence/stage-d-ble.md) |
| C++生产协议 T08/T09/T10/T13/T14/T15、通用指令参数 A03 | `scripts/firmware-test` | 0，7318断言，ASan/UBSan未报告错误；[日志](evidence/firmware-host-test.log)；实际使用生产解析器和7个冻结bin |
| StickS3固件编译及资源 A04 | `scripts/firmware-build` | 三次均0；[阶段D](evidence/stage-d-firmware.md)、[最终原始构建日志](evidence/firmware-build-20261211-195112-740179.log)、[资源JSON](evidence/firmware-build-20261211-195112-740179.json) |
| 分区不改变 A04/A08 | 本地读取比较新旧 `partitions.bin`，再核对真实整片备份 | 相同；[初次比较](evidence/partition-comparison.json)、[真实核验与仅 app0 写入记录](evidence/stage-f-hardware-handoff.md)。未重写分区表 |
| 安装前备份检查器 | `scripts/firmware-inspect-backup <本地整片备份.bin>` | 三组合成测试保留；真实备份因非空 OTA 仍为2/BLOCKED，经独立人工核验标准 bootloader/OTA 模板与app0后获授权继续；[说明](evidence/stage-f-hardware-handoff.md) |
| 真实设备备份、固件安装与启动 | esptool `read_flash` / 仅 app0 `write_flash`，详见阶段 F 完整命令 | 0 / 0，整片备份与写入哈希已校验；真实启动及内存已记录，[阶段 F](evidence/stage-f-hardware-handoff.md) |
| iPhone 签名、安装与运行 | xcodebuild、严格 codesign 验证、devicectl install / 只读进程查询 | 最终构建/验签/安装均0；PID 753证明实际运行；此前签名与启动失败全部保留，[阶段 F](evidence/stage-f-hardware-handoff.md) |
| H01 冻结核心场景 | 真实手机操作与硬件现场确认，结合设备串口与手机导出 | **PASS（人工真机验收）**：Ready、Hello、清屏、A/B回传、IMU启停、ping均有用户确认；早期逐条响应未全部留存，扩展绘图/亮度逐项视觉检查不在此结论内，[阶段 F](evidence/stage-f-hardware-handoff.md) |
| H02 冻结核心场景 | Ready后真实关机/开机，不点手机连接；主动断开至少10秒，再手动连接 | **PASS（用户现场确认）**：关机后开机自动恢复Ready且Hello成功；主动断开保持未连接，手动连接恢复。最后断电测试时串口捕获已到期，没有该轮重启报文或精确退避时刻，[阶段 F](evidence/stage-f-hardware-handoff.md) |
| H03 真实持续采集并发指令 | iPhone 真实 BLE：目标10 Hz，采集中发送3次text、1次clear、1次ping，停止后导出 | **PASS（人工真机验收，无单一测试进程退出码）**：148.348270458秒、1468样本、9.895632726 Hz，累计missing/duplicate/error均0；[原始导出](evidence/hardware-install-20261211-201940/iphone-h03-export.txt)、[分析](evidence/hardware-install-20261211-201940/iphone-h03-analysis.json)、[独立72秒观察窗口](evidence/hardware-install-20261211-201940/h03-observation-end.json) |

固定用例不是只靠测试数量覆盖：

| ID | 已实际验证的关键情景 | 对应证据 |
|---|---|---|
| T01 | 握手回包前不Ready；能力缺失拒绝；UI模拟连接Ready | 阶段B `testT01ReadyOnlyAfterHandshakeAndCapabilities`、UI主流程 |
| T02 | 模拟蓝牙关/拒绝/不支持的明确错误；扫描10秒结束 | 阶段B `testT02UnavailableAndFiniteScan`；系统行为未测 |
| T03 | 连接中取消，旧成功回调不能进入Ready | 阶段B `testT03CancelConnectingIgnoresLateCallbacks` |
| T04 | 断线取消请求，1/2/4秒有限重试、重握手、无重放 | 阶段B两个T04测试 |
| T05 | 主动断开及后台不重连 | 阶段B T05、UI主流程断开 |
| T06 | 外设已执行但无回复仍超时失败；UI不显示成功 | 阶段B T06、UI `testT06NoDeviceResponseShowsFailure` |
| T07 | 重复/未知/过期ID不会完成新请求 | 阶段B T07 |
| T08 | 7个固定样本全部切分位置、UTF-8逐字节、多帧 | Swift ProtocolTests + C++生产协议测试 |
| T09 | 非法长度、超限、坏JSON/UTF-8/版本、2秒半帧超时、清理 | Swift三个T09测试 + C++ ASan/UBSan |
| T10 | 旧代号帧/半帧/回调不污染新连接 | Swift T10；C++ reset后新帧独立 |
| T11 | 协议解析后的屏幕状态、Hello/清屏/ping/图元/亮度；非法参数不改变状态 | Swift T11、UI主流程、C++参数验证 |
| T12 | 按键类型、计数、接收时间与设备时间分离，列表有界 | Swift T12、UI模拟按钮 |
| T13 | 150显式样本→120滑窗；停止与旧stream隔离；静默时间计入全程频率 | Swift T13及静默统计测试、UI实际模拟流、C++停止队列 |
| T14 | IMU期间8个请求、9条拒绝、响应正确匹配；响应先于write完成 | Swift T14及提前响应测试、UI采集中ping、C++输出队列 |
| T15 | Swift与C++直接读取同一冻结字节文件，双方编码/解码与语义验证 | Swift ProtocolTests + C++生产协议测试；没有重生成固定预期 |

阶段记录：[A 环境与冻结](evidence/stage-a.md)、[B 核心](evidence/stage-b.md)、[C App](evidence/stage-c.md)、[D BLE](evidence/stage-d-ble.md)、[D 固件](evidence/stage-d-firmware.md)、[E 首次交接](evidence/stage-e.md)、[F 后续真实硬件操作](evidence/stage-f-hardware-handoff.md)。A–E 保留当时事实，当前结论以本报告与阶段 F 为准。

H03 满足冻结契约的“连续至少60秒且同时发命令、记录真实样本/延迟/丢失/错误”。全程1468样本及missing/duplicate/error=0来自 App 独立累计统计；受300条日志上限影响，原始导出只保留尾部296个IMU样本（seq 1353–1648，约29.795秒）和stop/memory的4条请求/响应。这部分可逐条审计，不能声称全程1468包均留存并逐包审核；seq是连接内累计序号，1648不是本轮样本数。

最后一次 ping RTT 为 **67.755 ms**，不是均值、最大值或完整延迟分布。导出中stop同ID响应为ok，其后没有新样本。序号缺口为0是应用层观测，不代表测量了无线链路的底层重传。独立72秒观察窗口包含在148.348秒完整采集中，两个时长不应混用。

## 已实现但未验证

以下代码/功能已实现，实际设备结果不能由编译推断：

- **H01扩展检查**：通用绘图/亮度已有真实请求，逐项视觉结果尚未全部询问；完整能力payload与早期手机逐条响应也未全部保留。冻结H01核心操作已经通过，不把扩展检查或日志留存范围混为同一结论。
- **H02附加检查：NOT RUN**。冻结核心的真实关机开机自动恢复、主动断开不重连已通过；重试耗尽、后台/撤权后的系统行为、连接途中取消的真实设备场景未逐项实测。具体1/2/4秒退避次数与时刻没有现场报文证据，只有纯逻辑测试，不能虚构精确时序。
- **T02系统部分：NOT RUN**。真实iPhone蓝牙权限弹窗、拒绝授权、蓝牙关闭和恢复提示。
- 字体大小/深色模式使用原生语义组件；未宣称完成全套VoiceOver、所有设备尺寸与辅助功能认证。

## 未实现或阻塞

- 首次交付的签名/设备阻塞已解除，App与固件均已安装运行，冻结契约中的核心真机验收已完成。未完成的是上述附加异常检查、绘图/亮度逐项视觉检查等扩展验证，继续明确标注未实测，不更改冻结标准。
- 中文字体、后台长期连接、身份配对认证、Wi-Fi/云端、OTA、其他设备、规则编辑器、动态脚本、App Store发布未实现，均不在本期授权范围；没有以此降低H01–H03的核心验收标准。

操作步骤：[iPhone安装](iphone-install.md)、[固件备份/安装/恢复](firmware-install.md)、[人工真机验收表](hardware-acceptance.md)。

## 固件空间的真实口径

| 指标 | 实际值 |
|---|---:|
| Flash 链接占用 | 1,209,357 bytes |
| 实际应用分区容量（app0，app1同大小） | 3,342,336 bytes |
| 按链接口径剩余 | 2,132,979 bytes |
| 完整 firmware.bin | 1,209,728 bytes |
| 按完整二进制口径剩余 | 2,132,608 bytes |
| 静态 RAM 占用 / 链接预算 | 62,344 / 327,680 bytes |
| 静态 RAM 剩余预算 | 265,336 bytes |
| H03前串口：heap_free / heap_min / heap_largest / psram_free / tx_dropped | 227592 / 226228 / 217076 / 8386051 bytes / 0 |
| H03后BLE响应：heap_free / heap_min / psram_free / tx_dropped | 227728 / 225820 / 8386051 bytes / 0 |
| H03后串口：heap_free / heap_min / heap_largest / psram_free / tx_dropped | 227588 / 225820 / 217076 / 8386051 bytes / 0 |

这不是把8MB整片Flash都当作应用空间，也没有把静态RAM余量当作运行空闲堆。最终固件SHA-256：`07a891e90ab4486ae129c3e7a6fa91638f5005ae025ca541bae4253fed9df728`。

本轮硬件测试没有重新编译固件，静态资源值不变。BLE响应构造与稍后的串口打印分别读取堆，临时字符串/队列分配会改变瞬时值；不能相减不同采样点的heap并宣称证明“无内存泄漏”。本次记录实际数值与最低堆变化，长期稳定性需要更长测试。

## 失败与修复记录

初始沙箱阻止Swift默认缓存/CoreSimulator服务，改用明确缓存位置或允许开发工具环境后继续；未假装首次成功。UI初次构建出现Debug同时链接x86_64与仅arm64的包产物，修正ONLY_ACTIVE_ARCH。禁用模拟器签名的一轮运行器启动等待被主动中断，结果不计通过。恢复模拟器本地ad hoc签名后，第一轮实际UI测试因LabeledContent合并可访问性元素而失败；截图确认App实际Ready，随后为状态/计数提供明确的accessibilityLabel/value，并保持严格状态与样本断言，重跑通过。原日志和结果bundle均保留，没有删除失败结果或放宽固定验收。

## 文件与指纹

所有新内容位于 `PocketLab/`。原有 `src/`、`include/`、`platformio.ini`、`README.md`、测试、脚本和旧固件产物均未改动，见基线校验。当前目录没有Git仓库，不能提供commit；交付源码与产物使用SHA-256记录。`specs/FROZEN.sha256`固定输入与验收；`docs/evidence/delivery.sha256`保留首次交付清单，不为后续Team配置或文档更新重写历史。后续真实App指纹和设备证据另存阶段F目录。运行缓存、Xcode DerivedData、PlatformIO依赖缓存不属于源码清单。

## 本次真机交接文件指纹

[handoff-20261211.sha256](evidence/handoff-20261211.sha256) 记录本次工程、文档和硬件证据的当前 SHA-256；原 `delivery.sha256` 保留为首次交付历史。验收契约及原鼠标项目文件分别按 `FROZEN.sha256` 和 `baseline.sha256` 核验，本次仍为 11/11、26/26 通过。
