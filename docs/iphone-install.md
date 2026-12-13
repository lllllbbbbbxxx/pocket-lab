# 在 iPhone 上安装 Pocket Lab

当前交付的工程最低支持 iOS 17，使用 SwiftUI、Swift Charts、Core Bluetooth，不需要第三方 App SDK。模拟器能验证界面和模拟协议，但不能验证 iPhone 到 StickS3 的真实 BLE 链路。

当前 V0.3 开发版为 0.3.0 / build 4，使用 `feat/v0.3-composable-creations` 分支，并复用原 StickS3 固件。安装后参照 [V0.3 作品指南](creations-v03.md) 和 [V0.3 验证记录](evidence/v0.3-validation.md)。V0.2 已完成的真机验证见 [历史记录](evidence/v0.2-validation.md)。

## 先用模拟器运行

1. 用 Xcode 打开 `PocketLab/ios/PocketLab.xcodeproj`。
2. 选择 `PocketLab` scheme 和一个 iPhone 模拟器，点击 Run（⌘R）。
3. 在设备页选择“模拟设备”，扫描并连接。页面必须显示模拟标识。
4. 进入实验页发送 Hello、清屏、模拟按键、开始/停止运动采集；控制台可以 ping、清空与分享日志。

模拟器运行不需要 Apple 账号或签名证书。首次启动模拟器可能较慢。不要用模拟器蓝牙结果判断硬件是否正常。

## 安装到自己的 iPhone

1. 在 Xcode → Settings → Accounts / Apple Accounts 中登录你自己的 Apple 账号。个人测试可使用 Personal Team；无需把密码、证书或私钥发给任何人。
2. 打开工程，选择 `PocketLab` target → Signing & Capabilities，勾选 Automatically manage signing，Team 选择自己的团队。如果默认 Bundle Identifier 被占用，改成自己唯一的标识，例如 `com.yourname.pocketlab`。UI test target 如需签名也选择相同团队。
3. 用数据线连接并解锁 iPhone，完成“信任此电脑”。在 Xcode 的设备窗口确认设备可用。
4. 按 Xcode 提示，在 iPhone 设置 → 隐私与安全 → 开发者模式中启用，重新启动后再次确认。如果没有此项，先让 Xcode 与设备配对。
5. 在 Xcode 运行目标中选择自己的 iPhone，点击 Run。若系统要求信任开发者，按设备提示在设置中完成。Personal Team 的签名有时效，以 Xcode 当前提示为准，过期后重新运行安装。
6. 首次选择“真实设备”扫描时，允许 Pocket Lab 使用蓝牙。拒绝后可在系统设置中重新允许。
7. 只有 StickS3 已经经过你授权刷入配套固件时，才会广播 Pocket Lab 服务。原来的蓝牙鼠标固件不会被本 App 当作兼容设备连接。

首次交付时的检查结果是：没有有效 code signing identity，已配对 iPhone 显示 unavailable；当时完成的是无签名构建，并非已安装到手机。

2026-12-11 后续交接时，用户已登录 Personal Team，本机 Team 已配置在不提交的 `ios/Signing.local.xcconfig`，StickS3 配套固件也已获授权安装。一次实际签名构建退出 **65**：Apple 返回该团队没有已注册设备，因此未生成 provisioning profile；iPhone 此时仍显示 unavailable。这是设备注册/签名准备阻塞，不是代码编译错误，也不是需要提供账号密码。

最新进展：iPhone 15 / iOS 27.3（24C65）已连接并信任电脑，Developer Mode 已开启，开发镜像（DDI）已就绪。重新请求钥匙串授权后，签名构建 **退出 0 / BUILD SUCCEEDED**，严格签名校验 **退出 0**；`devicectl` 安装也**退出 0**，`com.pocketlab.app` 已安装到这台 iPhone。此前的失败记录全部保留，详见[硬件交接证据](evidence/stage-f-hardware-handoff.md)。

首次启动曾被 iOS 以 Security 错误拒绝（CoreDevice 10002，退出 1）。用户随后在“设置 → 通用 → VPN 与设备管理”完成开发者 App 信任；再一次远程启动因锁屏（Locked）退出 1。用户解锁打开后，只读进程查询已实际发现 `PocketLab.app`（PID 753），确认 App 正在真实 iPhone 上运行。两次启动失败均保留在证据中，没有当作启动成功。“信任此电脑”与“信任开发者 App”是两个不同步骤。

本次 Personal Team profile 到期时间为**北京时间 2026-12-18 20:27:17**；到期后需要通过 Xcode 重新签名安装。无需提供 Apple 账号密码、证书或私钥。

**App 已安装并实际运行，冻结契约中的核心真机验收 H01、H02、H03 均已通过。** 用户确认Hello/清屏、A/B回传、IMU启停、ping、关机开机自动恢复及主动断开，另有148.348秒、1468样本的真实采集统计。附加未实测项与日志保留边界见[硬件验收表](hardware-acceptance.md)。

## 只有一根数据线时

1. StickS3 固件现已安装好。先确认它有电，拔下它的 USB 数据线，让它用电池开机。
2. 将同一根线接到 iPhone 和 Mac，解锁 iPhone，完成信任电脑与 Developer Mode 提示。
3. 本次 App 已安装并信任，直接在手机上打开 Pocket Lab。以后重新安装时，在 Xcode 选择这台 iPhone 并 Run，并按需完成系统提示。
4. iPhone 可以继续连着 Mac，StickS3 靠电池工作。手机选择“真实设备”，扫描并点选 StickS3；两者通过蓝牙通信，不需要互相连线。
5. 先按[H01 清单](hardware-acceptance.md)验证 Hello、按键、IMU 和 ping。需要读取 StickS3 串口日志时，再停止当前测试并把线换回 StickS3；换线或打开串口可能复位设备，不能算作不中断的 60 秒测试。

## 后续无线安装

初次通过 USB 与 Mac 配对后，Xcode 可在设备与 Mac 位于可互通网络、设备被 Xcode 发现时无线安装后续开发版。公共 Wi-Fi 可能隔离客户端；此时 `devicectl` 显示 `unavailable`，需要换到可互通的网络或临时接回数据线。2026-12-13，已配对 iPhone 在 Wi-Fi 下显示 `available (paired)`，V0.3 0.3.0/build4 已无线安装，且从手机读回了版本号；作品与 StickS3 的 V0.3 真机验收仍待执行。

若以后需要手机自行下载更新，需配置 TestFlight 或符合 Apple 签名与设备注册要求的分发方式；本机 Personal Team 的开发版不能简单通过 AirDrop 发送一个 IPA 来升级。参考 [Apple 设备无线配对说明](https://developer.apple.com/documentation/xcode/pairing-your-devices-with-your-mac) 与 [TestFlight 概览](https://developer.apple.com/help/app-store-connect/test-a-beta-version/testflight-overview/)。

连接和运行 App 过程中需要用户在 iPhone 上确认系统提示；不要把 Apple 账号密码、证书或私钥发到聊天中。

## 蓝牙和前台规则

连接动作只针对你点选的设备。发现服务、确认通知订阅、完成能力握手后才显示“已就绪”。蓝牙关闭、权限拒绝、超时会显示错误。进入后台会断开并停止实验；返回前台后请手动连接。

意外断开时，仅在前台对刚才选择的设备有限重试；主动断开不会重连。重连成功也不自动恢复 IMU 或重发屏幕指令，需手动开始新实验。

参考：[Apple 真机运行与签名](https://developer.apple.com/documentation/Xcode/running-your-app-on-simulated-or-physical-devices)、[启用 Developer Mode](https://developer.apple.com/documentation/xcode/enabling-developer-mode-on-a-device)、[Personal Team](https://developer.apple.com/help/account/basics/about-your-developer-account/)。资料核对日期：2026-12-11；不同 Xcode 版本菜单名称可能略有差异。

## App 安装后只有一根数据线的用法

安装并信任开发者后，iPhone 可以拔线独立运行 App。如果 StickS3 电量不足或熄屏，可把同一根线换回 StickS3 给它供电，再从手机 App 连接。BLE 测试不要求手机始终连着 Mac。当前已通过进程查询确认 App 在真实 iPhone 上运行；蓝牙通信验收另见阶段 F 和硬件验收表。
