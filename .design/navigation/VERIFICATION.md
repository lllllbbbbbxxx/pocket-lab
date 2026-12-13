# 0.3.1 build 6 界面验证

本轮使用本机 iPhone 17 Pro 模拟器和软件设备。没有使用 iPhone 镜像。没有安装到手机或者改动固件。以下是分阶段运行的用例，按不同用例计数。

| 用例 | 观察与断言 | 结果 |
| --- | --- | --- |
| DeviceArchitectureUITests.testSwitchingTargetsPreservesStickStateAndIsolatesEInkResult | 切换后原设备计数保留，另一台的反馈不会串入 | 通过 |
| PocketLabUITests.testT01T05T11T12T13T14MockEndToEnd | 模拟连接、发文字、清屏、按键、运动采集、Ping、停止和断开 | 通过 |
| CreationV03UITests.testSaveReopenAndRunFourStepWorkAfterRelaunch | 编辑四步作品，保存、重新打开、运行并核对设备回执，应用重启后保持已停止 | 通过 |
| DisplayBlockUITests.testRobot | 可编辑矩形填充，像素机器人运行八步后出现图形预览 | 通过 |
| NavigationUITests.testNavigateAndInspect | 无设备返回入口、扫描结果清理、能力详情、编辑初态、日志筛选 | 通过 |
| LabCore 的 SessionTests 与 LogPresentationTests | 验证摘要与原文分别保留，失败重连可以筛选，同步检查现有会话行为 | 19 项通过 |

本轮没有进行 H01–H03 真机复验。模拟器不验证实际蓝牙连接、屏幕效果和摇晃灵敏度。涉及这些结论时需另行使用真实设备。

最后一次 NavigationUITests 复测通过。后两次模拟器测试的 XCTest 输出均报告 0 失败，但 xcodebuild 在用例完成后没有退出，手动结束了进程，完整 xcresult 不可用。已单独保留首页、作品和控制台截图。截图后调整了模拟设备说明文字颜色，并避免在尚未发送或采集时提示重新操作。

最终两个小改动已通过 iOS 模拟器 SDK 的 Swift 类型检查，未重复运行界面测试。
