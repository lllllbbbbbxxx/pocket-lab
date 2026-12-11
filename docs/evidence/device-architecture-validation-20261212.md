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

## 真机边界

修改后 iPhone App 的真实 BLE 回归：**NOT RUN**。已有 v0.1 历史真机证据保留，但不能当作本次修改后 App 已通过。MockEInkDevice 的测试只证明软件架构扩展，不证明任何真实墨水屏兼容性。

本次未编译新固件、未烧录、未修改分区；上述固件主机测试编译的是电脑上的协议验证程序，不是设备固件资源测量。
