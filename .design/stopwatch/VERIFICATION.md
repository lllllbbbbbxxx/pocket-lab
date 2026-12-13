# 摇晃计时 · 0.3.2 (7)

2026-12-13 至 14 日在 Mac 进行验证。未改动固件、安装手机版本或使用镜像。

- Swift 作品测试与秒表测试共 24 项通过，0 失败。使用 `swift test --package-path packages/LabCore -j 2 --filter 'StopwatchTests|Creation'`。覆盖切换和继续的差别、防抖与回落、断开与后台停止、旧作品解码、保存和重载。
- iOS 模拟器版 App 和 UI 测试程序完成编译。已核对模拟器包中的版本与构建号。
- 在独立 iOS 26.0.1 模拟器运行时执行 Smoke.swift，通过。程序链接上述模拟器构建的 LabCore.o，使用独立的临时目录，在模拟传输层注入样本。第一次从 0.00s 更新至 1.04s，第二次定格在 1.11s，等待一秒后不变，第三次从 0.00s 重计。停止后采集释放。读数仅为本次运行的例子。
- XCUITest 未完成。iPhone 17 Pro 模拟器安装测试程序后，CoreSimulator 启动请求约 15 分钟没返回，手动中断。结果包未完整写入。后续模拟器重启也未能及时完成。独立运行时测试不覆盖编辑器界面操作、实体设备显示或真实 BLE 时序。界面用例保留在 ios/PocketLabUITests/StopwatchUITests.swift。
- 新增验收指纹与 v1、作品 v0.3 等清单校验通过。旧版 CREATIONS-V02-FROZEN 和 DEVICE-ARCHITECTURE-FROZEN 清单中的 DeviceSession.swift、Models.swift 两项与旧校验值不一致。两文件均与本轮开始时的 776e29a 一致，原清单未改动。
