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

独立审查补充了 M07 已要求但初版测试未直接覆盖的 `Task.cancel()` 与同设备并发 busy：在新生产源文件落盘前新增 `DeviceCancellationTests.swift` 1 项，并以独立 `specs/DEVICE-CANCELLATION-FROZEN.sha256` 固定，commit `caca476`。没有修改、删除或放宽原 12 项新测试与旧测试；预期完整核心测试数为 35（旧 22 + 架构 12 + 取消 1）。

## 核心适配阶段

| 检查 | 实际结果 |
|---|---|
| 首次生产编译 | FAIL：一处 `Void` continuation 类型无法推断；修复生产代码显式类型，测试未改 |
| 完整 Swift 核心测试 | PASS：35 项、0 失败，`swift test` exit 0；本机日志 `docs/evidence/device-architecture-core-35.log` |
| 新设备扩展 | 同一个文字积木实际更新两个后端；三设备身份/状态/事件隔离；不同编码/颜色/字节与刷新限制；unsupported、busy、断开与 Task 取消均通过对应测试 |
| 保护文件 | PASS：原契约11、架构冻结30、附加取消1、原工程26项指纹一致 |

核心新增四个源文件，未改旧 Session、Protocol、Transport、Models、MockTransport、CoreBluetoothTransport 或固件。独立代码复核和 iOS 集成测试继续进行，结果另记。

独立复核后的核心修正：旧异步操作恢复时，日志收集使用当前 transport 代号，避免给新连接日志贴旧代号；换连接时清除旧操作错误，避免掩盖新的真实连接错误。只修改 `StickS3Adapter.swift`，相关架构/取消 **13 项复测 PASS，exit 0**；日志 `docs/evidence/device-architecture-review-13.log`。旧 22 项通信测试对应源码没有再改动。

## 真机边界

修改后 iPhone App 的真实 BLE 回归：**NOT RUN**。已有 v0.1 历史真机证据保留，但不能当作本次修改后 App 已通过。MockEInkDevice 的测试只证明软件架构扩展，不证明任何真实墨水屏兼容性。

本次未编译新固件、未烧录、未修改分区；上述固件主机测试编译的是电脑上的协议验证程序，不是设备固件资源测量。
