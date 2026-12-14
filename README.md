# Pocket Lab V0.4.1 组合创作与设备电量

<img src="docs/brand/pocketlab-logo-horizontal.png" alt="Pocket Lab" width="560">

面向硬件初学者的 iPhone 原生随身创意实验室：Less coding. More tinkering.。设备提供不同的能力，手机用功能积木探索和组合。StickS3 是第一种真实设备，目前通过 BLE 显示文字、接收实体按钮和三轴加速度；独立的 Mock E-Ink 用于验证另一种能力组合。两种模拟设备都明确标识来源，便于不接硬件时学习和测试。

**在「作品 → 填入示例」里试试电子骰子、反应力挑战和运动挑战。** 选择模拟设备可直接体验。试完点「停止」，展开步骤修改范围、判断或文字，再保存到本机。也可以从空白草稿开始，用前面步骤的数字来显示、等待或判断。

**连接支持电量的设备后，顶部会显示估算电量。** 在「作品 → 添加动作 → 数字与判断」选「读取电量」，可以显示百分比或用它判断电量是否过低。StickS3 需要固件 0.1.1 才能上报电量，0.1.0 仍可使用原有功能。参见[电量使用与真机验证记录](docs/evidence/battery-validation.md)。

更多说明见 [V0.4 操作、执行轨迹及测试边界](docs/evidence/v0.4-validation.md)、[历史绘图作品说明](docs/creations-v03.md) 和 [V0.3 验证记录](docs/evidence/v0.3-validation.md)。

V0.2 的 App 0.2.0/build3 已装到真实 iPhone，按键作品、计数器、原实验功能和超过 60 秒的运动采集已经由用户现场验证，详见 [V0.2 记录](docs/evidence/v0.2-validation.md)。V0.3 核心与模拟器结果单独记录；不能将旧版真机结论直接算作新版通过。

已发布基线 `v0.1.0-ble-baseline` 的 H01、H02、H03 曾在真实 iPhone / StickS3 通过：历史连续采集148.348秒、1,468个样本、9.8956 Hz。见 [原版测试报告](docs/test-results.md)；这些历史结果不代替 V0.2 回归。原鼠标项目及完整Flash备份仍在本机保留，没有更改分区。

## 立即运行

用 Xcode 打开 [ios/PocketLab.xcodeproj](ios/PocketLab.xcodeproj)，选择 `PocketLab` scheme 与 iPhone 模拟器，⌘R。设备页选择“模拟设备”→扫描→连接；再进入实验页发送 Hello、清屏、模拟按键、开关运动采集。控制台可以 ping、分享日志、执行能力允许的基础绘图指令。

进入“作品”，选择触发、添加执行动作、点击运行。模拟 A/B 在实验页操作；切换普通页签保持作品运行。计数器只需依次添加“手机计数 +1”和“显示文字”，文字来源选择“当前计数”。停止后不再处理按键。

在设备页点“添加虚拟墨水屏”，它允许 UTF-8 文字、只提供黑白，没有按键和运动区块。作品选择“手机手动触发”，复用同一个显示积木；切换目标会停止作品。Mock E-Ink 不代表真实电子墨水屏已经兼容。见 [版本管理规则](docs/version-control.md)。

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

独立从 GitHub 克隆不包含上一级旧鼠标工程，完整 `verify-fingerprints.py` 会如实报告这些原工程文件缺失；不能把它记为通过。仅核验本仓库的固定契约/测试/受保护源代码可运行 `shasum -a 256 -c specs/*FROZEN.sha256`。旧冻结清单与当前版本的差异见对应版本验证记录。

## 项目怎么分工

- `packages/LabCore/`：能力、功能积木、单设备作品运行器、设备注册/适配、原协议会话/超时/取消/重连、两类模拟设备和单元测试。
- `ios/`：原生 SwiftUI + Charts、Core Bluetooth 适配器、可运行 Xcode 工程与 UI 测试。
- `firmware/sticks3/`：屏幕文字/清屏/像素/线/矩形/亮度、按键、IMU、内存测量、BLE 与设备能力查询。
- `specs/`：冻结验收契约、协议、双方共用的二进制样本及 SHA-256。
- `docs/`：阶段证据、安装交接、架构和中文阅读指南。

StickS3 是通用硬件终端：它执行基础指令，手机组合玩法、计算和管理数据。固件没有为每种玩法堆一套应用；也没有引入 Wi-Fi、脚本引擎或其他大型业务依赖。

## 学习与真机交接

- [App图标、高清Logo与设计提示词](docs/brand/README.md)。
- [V0.2 作品指南与真机清单](docs/creations-v02.md)、[main 基线审查与最小范围](docs/v0.2-plan.md)、[V0.2 实际测试记录](docs/evidence/v0.2-validation.md)。
- [初学者代码阅读指南](docs/code-reading-guide.md)：从发送 Hello、运动数据、断线重连三条路径开始。
- [架构与长期原则](docs/architecture.md)、[本次实际代码审查](docs/architecture-review-20261212.md)与[协议 v1](specs/protocol-v1.md)。
- [下一块硬件接入指南](docs/adding-device.md)与[新增架构验收标准](specs/device-architecture-acceptance.md)。
- [iPhone 安装与签名](docs/iphone-install.md)。
- [StickS3 备份、分区核对、烧录与恢复](docs/firmware-install.md)：只有获得明确授权后才替换应用，不擅改分区。
- [真实硬件 H01–H03 验收清单](docs/hardware-acceptance.md)：包含 60 秒连续采集与运行内存记录。
- [实际测试报告与验收映射](docs/test-results.md)。

## 已知边界

StickS3 中文显示未保证，首版只接受最多 160 bytes 的 ASCII 文本；其他设备的文字限制由各自能力声明。曲线最多 120 点，日志最多 300 条，累计样本与缺口另行统计。进入后台停止会话；StickS3 意外断开只在前台有限重连，不恢复旧实验或重发指令。

作品当前只有手机前台、单设备 When–Do；用户主动保存的作品进入本机作品库，临时草稿不会自动保存。停止、切换目标、断线/重连和后台会结束当前作品，需手动运行。没有完整拖拽编辑器、跨设备调度、MicroPython 或设备脱离手机独立运行。三轴加速度的单位是 g，不把它标为 XYZ 姿态角。

自定义 BLE UUID 不等于身份认证；本期未实现配对认证，只适合受控实验环境，不传敏感信息，不用于安全关键控制。模拟数据、无签名构建与 host C++ 测试都不能证明真实射频、传感器、LCD 或运行内存已经通过验收。
