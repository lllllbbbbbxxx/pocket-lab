# Pocket Lab v0.1

面向硬件初学者的 iPhone 原生随身创意实验室：Less coding. More tinkering.。设备提供不同的能力，手机用功能积木探索和组合。StickS3 是第一种真实设备，目前通过 BLE 显示文字、接收实体按钮和三轴加速度；独立的 Mock E-Ink 用于验证另一种能力组合。两种模拟设备都明确标识来源，便于不接硬件时学习和测试。

**已发布基线 `v0.1.0-ble-baseline`：App 已安装到真实 iPhone，StickS3 已经授权切换；冻结契约中的核心真机验收 H01、H02、H03 均已实际通过。** 历史连续采集148.348秒，收到1,468个样本，实际9.8956 Hz；关机开机自动恢复与主动断开也得到用户现场确认。附加异常检查和证据保留边界见[原版测试报告](docs/test-results.md)。当前设备能力架构调整的结果单独见[本次验证记录](docs/evidence/device-architecture-validation-20261212.md)，修改后的 App 真机回归尚未运行。原鼠标项目及完整Flash备份已在本机保留，没有更改分区。

## 立即运行

用 Xcode 打开 [ios/PocketLab.xcodeproj](ios/PocketLab.xcodeproj)，选择 `PocketLab` scheme 与 iPhone 模拟器，⌘R。设备页选择“模拟设备”→扫描→连接；再进入实验页发送 Hello、清屏、模拟按键、开关运动采集。控制台可以 ping、分享日志、执行能力允许的基础绘图指令。

在设备页点“添加虚拟墨水屏”，再进实验页体验同一个显示文字动作；它允许 UTF-8 文字、只提供黑白，没有按键和运动区块。在“选择操作目标”切回原设备可以继续查看它自己的状态。Mock E-Ink 不代表真实电子墨水屏已经兼容。新架构代码位于 `feat/device-capabilities`，`main` 保留已验收基线，见 [版本管理规则](docs/version-control.md)。

最低 iOS 17，Swift Package 无第三方依赖。本机已验证 Xcode 26.0.1 / Swift 6.2 / iOS 26.0 SDK，基线在 iPhone 15 / iOS 27.3 与 StickS3 上进行过真实测试。真实入口不会自动回退模拟；硬件备份、个人签名和原始交接日志仅留在本机，详见[版本管理与证据边界](docs/version-control.md)。

## 可复现检查

以下在本目录 `PocketLab/` 中运行：

```sh
# 验收样本、原有项目与固件文件指纹；只读，不更新预期
python3 scripts/verify-fingerprints.py

# 通信核心与模拟设备，使用本地模块缓存
CLANG_MODULE_CACHE_PATH=/tmp/pocketlab-clang-cache \
  swift test --package-path packages/LabCore \
  --scratch-path /tmp/pocketlab-core-build \
  --cache-path /tmp/pocketlab-swiftpm-cache --disable-sandbox

# 生产固件协议代码的 C++ 契约检查（含内存/未定义行为检测）
scripts/firmware-test

# 编译固件，自动保存本次资源报告；不会上传
scripts/firmware-build

# iOS 编译，不需要签名账号
xcodebuild -project ios/PocketLab.xcodeproj -scheme PocketLab \
  -destination 'generic/platform=iOS' -derivedDataPath ios/.deviceDerivedData \
  CODE_SIGNING_ALLOWED=NO build

# Simulator UI 测试；若本机没有该机型，用 simctl list devices available 找可用项
xcodebuild -project ios/PocketLab.xcodeproj -scheme PocketLab \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' \
  -derivedDataPath ios/.derivedData -parallel-testing-enabled NO test
```

UI 测试保留模拟器的本地 ad hoc 签名，不需要开发者证书；不要把真机无签名 build 的参数带入 test。若在受限沙箱中运行，SwiftPM manifest sandbox、Xcode 缓存或 CoreSimulator 服务可能需要允许本地开发工具运行。所有实际失败与修复后的日志均保留于 `docs/evidence/`。

独立从 GitHub 克隆不包含上一级旧鼠标工程，完整 `verify-fingerprints.py` 会如实报告这些原工程文件缺失；不能把它记为通过。仅核验本仓库的固定契约/测试/受保护源代码可运行 `shasum -a 256 -c specs/FROZEN.sha256 specs/DEVICE-ARCHITECTURE-FROZEN.sha256 specs/DEVICE-CANCELLATION-FROZEN.sha256`。本机完整检查已经通过，证据范围见版本管理文档。

## 项目怎么分工

- `packages/LabCore/`：能力、功能积木、设备注册/适配、原协议会话/超时/取消/重连、两类模拟设备和单元测试。
- `ios/`：原生 SwiftUI + Charts、Core Bluetooth 适配器、可运行 Xcode 工程与 UI 测试。
- `firmware/sticks3/`：屏幕文字/清屏/像素/线/矩形/亮度、按键、IMU、内存测量、BLE 与设备能力查询。
- `specs/`：冻结验收契约、协议、双方共用的二进制样本及 SHA-256。
- `docs/`：阶段证据、安装交接、架构和中文阅读指南。

StickS3 是通用硬件终端：它执行基础指令，手机组合玩法、计算和管理数据。固件没有为每种玩法堆一套应用；也没有引入 Wi-Fi、脚本引擎或其他大型业务依赖。

## 学习与真机交接

- [初学者代码阅读指南](docs/code-reading-guide.md)：从发送 Hello、运动数据、断线重连三条路径开始。
- [架构与长期原则](docs/architecture.md)、[本次实际代码审查](docs/architecture-review-20261212.md)与[协议 v1](specs/protocol-v1.md)。
- [下一块硬件接入指南](docs/adding-device.md)与[新增架构验收标准](specs/device-architecture-acceptance.md)。
- [iPhone 安装与签名](docs/iphone-install.md)。
- [StickS3 备份、分区核对、烧录与恢复](docs/firmware-install.md)：只有获得明确授权后才替换应用，不擅改分区。
- [真实硬件 H01–H03 验收清单](docs/hardware-acceptance.md)：包含 60 秒连续采集与运行内存记录。
- [实际测试报告与验收映射](docs/test-results.md)。

## 已知边界

StickS3 中文显示未保证，首版只接受最多 160 bytes 的 ASCII 文本；其他设备的文字限制由各自能力声明。曲线最多 120 点，日志最多 300 条，累计样本与缺口另行统计。进入后台停止会话；StickS3 意外断开只在前台有限重连，不恢复旧实验或重发指令。

自定义 BLE UUID 不等于身份认证；本期未实现配对认证，只适合受控实验环境，不传敏感信息，不用于安全关键控制。模拟数据、无签名构建与 host C++ 测试都不能证明真实射频、传感器、LCD 或运行内存已经通过验收。
