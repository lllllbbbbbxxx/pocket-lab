# 文件变更清单

以下原始清单记录 v0.1 初建时的交付：当时开发文件新建于 PocketLab/，尚未建立 Git，以 SHA-256 记录基线。之后已建立仓库并按阶段提交；当前分支和版本见 [版本管理](version-control.md)。原鼠标工程保持独立。

本清单不列依赖缓存、DerivedData、构建中间产物和每次XCTest的内部bundle；实际命令日志、截图与阶段记录保留在 docs/evidence/。

## 新增源码与文档

- `.gitignore`
- `README.md`
- `docs/architecture.md`
- `docs/code-reading-guide.md`
- `docs/firmware-install.md`
- `docs/hardware-acceptance.md`
- `docs/iphone-install.md`
- `docs/test-results.md`
- `firmware/sticks3/.host-build/protocol-test`
- `firmware/sticks3/.host-build/protocol-test.dSYM/Contents/Info.plist`
- `firmware/sticks3/.host-build/protocol-test.dSYM/Contents/Resources/DWARF/protocol-test`
- `firmware/sticks3/.host-build/protocol-test.dSYM/Contents/Resources/Relocations/aarch64/protocol-test.yml`
- `firmware/sticks3/include/LabProtocol.h`
- `firmware/sticks3/platformio.ini`
- `firmware/sticks3/src/LabProtocol.cpp`
- `firmware/sticks3/src/main.cpp`
- `firmware/sticks3/test/protocol_test.cpp`
- `ios/PocketLab/ConsoleView.swift`
- `ios/PocketLab/CoreBluetoothTransport.swift`
- `ios/PocketLab/DeviceView.swift`
- `ios/PocketLab/ExperimentsView.swift`
- `ios/PocketLab/Info.plist`
- `ios/PocketLab/LabAppModel.swift`
- `ios/PocketLab/PocketLabApp.swift`
- `ios/PocketLab.xcodeproj/project.pbxproj`
- `ios/PocketLab.xcodeproj/xcshareddata/xcschemes/PocketLab.xcscheme`
- `ios/PocketLabUITests/PocketLabUITests.swift`
- `ios/README.md`
- `packages/LabCore/Package.swift`
- `packages/LabCore/Sources/LabCore/DeviceSession.swift`
- `packages/LabCore/Sources/LabCore/MockTransport.swift`
- `packages/LabCore/Sources/LabCore/Models.swift`
- `packages/LabCore/Sources/LabCore/Protocol.swift`
- `packages/LabCore/Sources/LabCore/Transport.swift`
- `packages/LabCore/Tests/LabCoreTests/ProtocolTests.swift`
- `packages/LabCore/Tests/LabCoreTests/SessionTests.swift`
- `scripts/firmware-build`
- `scripts/firmware-inspect-backup`
- `scripts/firmware-test`
- `scripts/verify-fingerprints.py`
- `specs/FROZEN.sha256`
- `specs/acceptance-v1.md`
- `specs/fixtures/README.md`
- `specs/fixtures/button.bin`
- `specs/fixtures/error.bin`
- `specs/fixtures/hello.bin`
- `specs/fixtures/imu.bin`
- `specs/fixtures/info.bin`
- `specs/fixtures/ok.bin`
- `specs/fixtures/utf8.bin`
- `specs/fixtures/v1.json`
- `specs/implementation-notes-v1.md`
- `specs/protocol-v1.md`

## V0.2 第一阶段新增与最小调整

| 文件 | 目的 |
|---|---|
| `packages/LabCore/Sources/LabCore/Creations.swift` | 新增定义、数据绑定、上下文和单设备运行器 |
| `packages/LabCore/Sources/LabCore/Blocks.swift` | 同一执行器增加手机计数动作，复用原显示路径 |
| `DeviceArchitecture.swift`、`StickS3Adapter.swift`、`MockEInkAdapter.swift`（均在 LabCore/Sources/LabCore） | 最小显式事件/连接订阅，不抢占底层会话回调 |
| `ios/PocketLab/CreationsView.swift` | 新增选择触发、添加动作、运行和确认结果的页面 |
| `ios/PocketLab/LabAppModel.swift`、`PocketLabApp.swift` | 唯一运行器与选目标/前后台生命周期，新增作品入口 |
| `ios/PocketLab.xcodeproj/project.pbxproj` | 新源文件、独立UI测试引用与App版本0.2.0/build2 |
| `CreationTests.swift`、`CreationUITests.swift` | 独立新增作品用例，原35核心/6UI不改 |
| `CreationReentrancyTests.swift`、`CreationObservationTests.swift` | 审查/回归发现问题后独立冻结：同步断开重入、只读导出不应产生空状态写入 |
| `specs/creations-v02-*.md`、`specs/CREATIONS-V02-FROZEN.sha256` | 实现前固定接口、验收与实际测试指纹 |
| `specs/CREATIONS-V02-REENTRANCY-FROZEN.sha256`、`specs/CREATIONS-V02-OBSERVATION-FROZEN.sha256` | 两个补充回归用例的实现前指纹，不改旧manifest和测试 |
| `scripts/verify-fingerprints.py` | 纳入新指纹核验 |
| `docs/v0.2-plan.md`、`docs/creations-v02.md`、`docs/evidence/v0.2-validation.md` | 基线审查、操作指南和真实测试记录 |
| `AGENTS.md`、README、架构/阅读/安装/版本文档 | 说明作品边界、长期约束及本次交接 |

既有 `DeviceSession`、`LabTransport`、`Models/DeviceInfo`、`Protocol`、`MockTransport`、`CoreBluetoothTransport` 和设备固件不因作品实现而改写。旧代码完整性由冻结指纹核验。独立审查发现的额外边界测试及修复以 [验证记录](evidence/v0.2-validation.md) 为准。

## 主要可运行产物

- `ios/PocketLab.xcodeproj`：Xcode打开，模拟器直接运行；真机须用户签名。
- `ios/.derivedData/Build/Products/Debug-iphonesimulator/PocketLab.app`：本次模拟器构建。
- `ios/.deviceDerivedData/Build/Products/Debug-iphoneos/PocketLab.app`：本次无签名iPhoneOS构建，不能直接当作已安装真机。
- `firmware/sticks3/.pio/build/pocketlab-sticks3/firmware.bin`：已编译、未烧录的固件。
