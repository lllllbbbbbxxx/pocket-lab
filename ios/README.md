# Pocket Lab iOS

用 Xcode 打开 `PocketLab.xcodeproj`，选择 `PocketLab` scheme。项目依赖本地 `../packages/LabCore`，最低 iOS 17，无第三方 iOS 依赖。

## 模拟器运行

选择已安装的 iPhone 模拟器后点击 Run。App 默认不连接任何设备：在设备页点“使用模拟设备”，然后“扫描设备”，再选择列表中的模拟设备。全部模拟操作通过协议字节进入 `MockTransport`，不直接修改 UI 为成功。

用于自动测试的启动参数：

- `--mock`：预选模拟模式，仍须扫描并点击连接。
- `--mock-timeout`：配合 `--mock`，模拟设备执行 `display.text` 后丢弃响应；UI 应显示超时失败，不宣称设备确认。
- `--uitesting`：测试标记，不改变协议或成功条件。

不使用这些参数运行时，真实模式不会自动回退到模拟模式。进入后台会断开并停止实验，返回后手动连接。

## 可复现命令

从 `PocketLab/` 运行（替换已安装模拟器的 ID，可用 `xcrun simctl list devices available` 查询）：

```sh
xcodebuild -project ios/PocketLab.xcodeproj -scheme PocketLab \
  -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath ios/.derivedData CODE_SIGNING_ALLOWED=NO build

xcodebuild -project ios/PocketLab.xcodeproj -scheme PocketLab \
  -destination 'platform=iOS Simulator,id=D405AC0E-32B3-4BED-873F-329FBDA9E689' \
  -derivedDataPath ios/.derivedData \
  -resultBundlePath docs/evidence/ios-ui-tests-local.xcresult \
  -parallel-testing-enabled NO test
```

`.xcresult` 必须是尚不存在的新路径。用 Xcode 打开可查看测试断言与截图附件。模拟器的编译与 UI 测试均不能替代 H01–H03 真实蓝牙验收。

## 入口

- `PocketLabApp.swift`：三个 Tab、前后台生命周期。
- `LabAppModel.swift`：明确选择真实或模拟 Transport；切换会话会重置页面的操作结果。
- `DeviceView.swift`：扫描、用户选择设备、取消、断开、能力展示。
- `ExperimentsView.swift`：屏幕确认状态、按键事件、基于实收数据的 Charts 曲线与统计。
- `ConsoleView.swift`：Ping、能力门控的基础指令、日志分享。
- `CoreBluetoothTransport.swift`：真实 GATT 服务发现、通知订阅、写入分片。
- `PocketLabUITests/PocketLabUITests.swift`：跨页面模拟操作流程及无响应失败测试。

真实 iPhone 安装须在 Xcode 的 Signing & Capabilities 中选择自己的 Team，并按主项目安装文档启用 Developer Mode。本工程没有包含证书、私钥或 Apple ID。
