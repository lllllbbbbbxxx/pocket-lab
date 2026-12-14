# StickS3 发现与找回 · 0.3.3 (8)

2026-12-14，本机软件验证。此前 docs/evidence/v0.2-validation.md 记录过广播不可见时设备已被连接。本次用户看到开机画面，固件仅在 setup 写入该文字。没有当前连接方、串口或广播记录，本次现场原因尚未确定。

- v1 和 BLE-RECOVERY 冻结校验均通过。未改动 Session、协议、固件或既有清单。
- swift test --package-path packages/LabCore -j 2 --filter 'SessionTests|DeviceCancellationTests' 通过 19 项，0 失败。
- Xcode Debug 的 iOS Simulator 与 iPhoneOS 构建均通过，两个包均为 0.3.3 (8)。沙盒内 codesign 验证报告信任链不可用，使用系统环境 codesign --verify --strict 验证通过。
- Smoke.swift 与 LabAppModel.swift、CoreBluetoothTransport.swift 一起面向 arm64-apple-ios17.0-simulator 编译，链接本次模拟器构建的 LabCore.o。在独立 iOS 26 模拟器运行时，首次缺少运行时目录导致 Foundation 初始化失败，补全临时目录和模拟器环境后通过，最终构建后复跑通过。覆盖无广播的系统候选、同名设备去重与选择、模拟握手、冷启动缓存、蓝牙关闭、后台、换轮、模拟设备隔离、10 秒空结果和取消连接。测试传输注入系统候选与协议帧，没有运行实际蓝牙查询。
- XCUITest、iPhone 安装、真实 BLE、系统已连接时找回、跨启动手动回连及 H01–H03 均为 NOT RUN。其他手机占用单连接的情况仍需原连接方主动断开。
