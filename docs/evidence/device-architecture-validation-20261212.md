# 设备能力架构验证记录

日期：2026-12-12。基线：`348f2e5` / `v0.1.0-ble-baseline`。本次在 `feat/device-capabilities` 分支工作，不烧录设备、不修改硬件分区。

## 实现前

| 检查 | 实际结果 |
|---|---|
| 原协议与原工程指纹 `python3 scripts/verify-fingerprints.py` | PASS：11 个冻结契约文件 + 26 个原工程文件 |
| 固件主机协议验证 `scripts/firmware-test` | PASS：7,318 checks；固定二进制样本、分帧、UTF-8、解析范围、超时、队列；这不是硬件测试 |
| 版本检查点 | 已推送基线 commit `348f2e5` 和 tag `v0.1.0-ble-baseline` |
| 新增 UI 验收测试语法 | 独立 Swift 类型检查 exit 0；4 项 UI 测试尚未运行 |
| 新增核心验收测试语法 / 实现前 RED | 12 项；Swift parse exit 0；`swift test --filter DeviceArchitectureTests` 编译 exit 1，缺少待实现的新类型，符合实现前状态；本机日志 `/tmp/pocketlab-architecture-red.log` |

冻结时新核心测试 SHA-256：`156b99b44140d9dff3dcf933a58843b5937ea39e345999d1e444aaf66d39bb31`；新 UI 测试：`7408889fc8e957dbdbe9df9171c5aec47621612a98640f37e3cc688567aea2f7`。API 文件中的“待冻结”是草案创建时的文字；本记录及冻结表确认其内容在正式实现前已冻结。

新增核心测试与 UI 测试先于生产实现创建，冻结表为 `specs/DEVICE-ARCHITECTURE-FROZEN.sha256`。后续阶段结果追加到本文件，不覆盖旧失败记录。

实施期间的独立审查补充了 M07 已要求但初版测试未直接覆盖的 `Task.cancel()` 与同设备并发 busy：追加 `DeviceCancellationTests.swift` 1 项，并以独立 `specs/DEVICE-CANCELLATION-FROZEN.sha256` 固定，commit `caca476`。这是加强既有取消验收的补充测试；没有修改、删除或放宽开发前冻结的原 12 项新测试与旧测试。完整核心测试数为 35（旧 22 + 架构 12 + 取消 1）。

## 核心适配阶段

| 检查 | 实际结果 |
|---|---|
| 首次生产编译 | FAIL：一处 `Void` continuation 类型无法推断；修复生产代码显式类型，测试未改 |
| 完整 Swift 核心测试 | PASS：35 项、0 失败，`swift test` exit 0；本机日志 `docs/evidence/device-architecture-core-35.log` |
| 新设备扩展 | 同一个文字积木实际更新两个后端；三设备身份/状态/事件隔离；不同编码/颜色/字节与刷新限制；unsupported、busy、断开与 Task 取消均通过对应测试 |
| 保护文件 | PASS：原契约11、架构冻结30、附加取消1、原工程26项指纹一致 |

核心新增四个源文件，未改旧 Session、Protocol、Transport、Models、MockTransport、CoreBluetoothTransport 或固件。独立代码复核和 iOS 集成测试继续进行，结果另记。

独立复核后的核心修正：旧异步操作恢复时，日志收集使用当前 transport 代号，避免给新连接日志贴旧代号；换连接时清除旧操作错误，避免掩盖新的真实连接错误。只修改 `StickS3Adapter.swift`，相关架构/取消 **13 项复测 PASS，exit 0**；日志 `docs/evidence/device-architecture-review-13.log`。旧 22 项通信测试对应源码没有再改动。

最终定点只读复核：上述核心问题、AppModel 连接尝试 token、UI 操作开始/结束双重连接代号检查均已修正，无剩余阻塞。此结论是代码审查，不替代后续界面测试和真机测试。

## iOS 集成阶段

首轮模拟器构建成功，6 项 UI 测试实际执行为 **2 PASS / 4 FAIL**。失败包括虚拟屏幕内容的无障碍精确值不匹配（2项），以及新切换测试/旧端到端测试找不到 `mockButtonA`（2项）。原超时失败提示测试和墨水屏不展示未支持功能测试通过。原始记录保留为 `docs/evidence/device-architecture-ui-1.log` 与同名 `.xcresult`。

这些失败不修改冻结测试来绕过；生产页面修复后完整重跑结果另行追加。

首轮附件进一步确认两处原因：Section 的无障碍 ID 覆盖了内部按钮 ID；多行 TextField 点击后的光标位置让输入编辑未删掉默认 `Hello`，真实虚拟后端因此收到 `HelloHello` 或中文后缀 `Hello`。修复为将区块 ID 放到 header、使用标准单行文字输入，并让预览的可访问值来自后端确认事件。没有把错误输入修剪成预期内容，没有伪造后端成功值；文字协议和编码限制未改。失败截图/层级附件保留本机并排除 Git。

独立 generic iOS 无签名构建：**PASS，exit 0，BUILD SUCCEEDED**。使用 `ios/.deviceDerivedData`，日志 `docs/evidence/device-architecture-ios-build.log`。这是 iPhone 目标构建，没有安装手机或执行真机 BLE。

第二轮 UI：**5 PASS / 1 FAIL**。4项新增架构 UI 与原超时提示已通过；原端到端流程点 A 后计数未增加。原始记录 `device-architecture-ui-2.log/.xcresult`。附件证实按钮滚动到固定目标头部下方，测试判定可点击，但实际点击被头部遮挡。这是生产布局问题：把三页固定 `safeAreaInset` 头部改为与 List 分离的 VStack，使列表视口在头部下方。测试继续保持原样；布局修改后需重跑完整6项和增量iPhone构建。

第三轮最终 UI：**6 PASS / 0 FAIL，xcodebuild exit 0**，测试总耗时228.484秒。包括原2项端到端/无响应回归，以及新增4项墨水屏和目标隔离测试。原主流程覆盖文字确认、清屏、A键、运动采集、Ping、停止与主动断开。源码自本轮启动后未改变，测试文件保持冻结SHA；日志 `device-architecture-ui-3.log/.xcresult`，附件与summary在忽略的 `device-architecture-ui-3-attachments/` 中。

最终布局修改后的 generic iOS 增量构建：**PASS，exit 0，BUILD SUCCEEDED**，日志 `device-architecture-ios-build-final.log`。已查看最终中文显示、切回原设备计数1、运动曲线、模拟Ping、超时失败、墨水屏控制台截图；目标来源清楚，已验证控件没有被头部遮挡。主审另行打开中文、切回和运动三张图片确认。截图仅为模拟器软件证据。

## 新验收逐项映射

| 标准 | 软件验证与结果 |
|---|---|
| M01 同一文字积木 | PASS：Architecture02 检查两种后端真实虚拟内容；UI Hello/中文发送确认 |
| M02 独立适配与保留生产 | PASS：两类Adapter实现独立，原Session/Transport/Protocol/MockTransport/BLE/固件指纹未变 |
| M03 按能力显示 | PASS：UI完整双向滚动检查墨水屏无按键/运动/清屏/Ping/原始指令控件 |
| M04 真实错误 | PASS：Architecture03–06，未连/未知/重复ID/不支持/非法参数明确拒绝且未执行；直接Adapter也不能绕过 |
| M05 多设备隔离 | PASS：Architecture07–08，两台同型号与一台EInk的状态/来源隔离；UI切回保留计数 |
| M06 不同硬件约束 | PASS：Architecture03/12与中文黑白UI，字节/颜色/编码/刷新间隔均按设备约束 |
| M07 完成/取消边界 | PASS：Architecture09–12及DeviceCancellationTests；确认前不成功，busy/断开/Task取消/迟到完成/失败均检查 |
| M08 UI目标隔离 | PASS：切换UI测试及独立代码审查；任务发起与返回均校验所捕获设备/连接代号 |
| M09 积木元数据 | PASS：Architecture01；定义含四类类型与输入输出、约束/结果/错误；执行器无型号分支 |
| M10 原有软件回归 | PASS：原22核心测试、原2UI测试、固件主机7318项、iOS构建与固定样本检查；真实BLE现场回归仍NOT RUN |

分享日志的原累计指标和原始TX/RX内容经源码复核保留，新增加设备ID、连接代号与MOCK/REAL来源标记；分享入口仍存在。没有用Mock结果替代真实硬件结果。

## 真机边界

修改后 iPhone App 的真实 BLE 回归：**NOT RUN**。已有 v0.1 历史真机证据保留，但不能当作本次修改后 App 已通过。MockEInkDevice 的测试只证明软件架构扩展，不证明任何真实墨水屏兼容性。

待现场验证（沿用原 H01–H03，不降低时长或通过标准）：

1. 安装新 App 后，连接现有 Pocket Lab 固件的 StickS3；验证握手、Hello、清屏、A/B 按键、加速度开始/停止、Ping 和设备内存查询。
2. 主动断开后保持未连接；重新手动连接；设备断电/恢复时前台有限重连且不重放旧操作。
3. 至少60秒、目标10Hz采集，同时发送屏幕指令与Ping，保存完整累计指标和运行内存，按原标准判断。
4. 新增架构项：真实Stick采集中添加/选择Mock E-Ink、发送文字、再次扫描再切回，确认真实连接和累计统计保持，文字只到明确目标，事件来源不混淆。

这些步骤仅需更新手机 App；本次没有新固件可烧录。安装步骤沿用 `docs/iphone-install.md`。真实多台 BLE 同时在线性能、真实墨水屏硬件、不同无线传输：均 **NOT RUN / 本阶段未实现**。

本次未编译新固件、未烧录、未修改分区；上述固件主机测试编译的是电脑上的协议验证程序，不是设备固件资源测量。
