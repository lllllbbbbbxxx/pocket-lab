# Pocket Lab iOS

用 Xcode 打开 `PocketLab.xcodeproj`，选择 `PocketLab` scheme。项目依赖本地 `../packages/LabCore`，最低 iOS 17，无第三方 iOS 依赖。

## 模拟器运行

选择已安装的 iPhone 模拟器后点击 Run。App 默认不连接任何设备：在设备页点“使用模拟设备”，然后“扫描设备”，再选择列表中的模拟设备。全部模拟操作通过协议字节进入 `MockTransport`，不直接修改 UI 为成功。

## 试用 0.4 的组合积木

模拟设备就绪后，到「作品 → 填入示例」选择电子骰子、运动挑战或反应力挑战，点「运行」。前两项点「模拟摇晃」，反应力挑战点「手动触发一次」，看到 GO 再点「模拟按键 A」。停止后点任一步可编辑。参见[操作与验证记录](../docs/evidence/v0.4-validation.md)。

### 自动测试参数

- `--mock`：预选模拟模式，仍须扫描并点击连接。
- `--mock-timeout`：配合 `--mock`，模拟设备执行 `display.text` 后丢弃响应；UI 应显示超时失败，不宣称设备确认。
- `--uitesting`：测试标记，不改变协议或成功条件。

不使用这些参数运行时，真实模式不会自动回退到模拟模式。进入后台会断开并停止实验，返回后手动连接。

## 找回 StickS3（0.3.3）

在「设备」页优先选「我的设备」里的 StickS3，点「重新连接」。用 0.3.3 成功连接一次后，本机会缓存最近一台真实设备的蓝牙标识。下次打开 App 可以从「上次连接」手动试连。缓存清除后需重新扫描。

「扫描蓝牙设备」在 10 秒内同时查找 Pocket Lab 服务广播和 iPhone 系统已连接该服务的设备。同名设备可按标识末四位区分。点选后等 App 显示「已就绪」再运行作品。

若扫描结果为空，请在其他手机或蓝牙工具里断开 StickS3，再重扫。固件开机时写入的 BLE ready 画面不会随连接状态实时变化。若仍找不到，请关闭占用连接的工具，重启 StickS3，保持 Pocket Lab 在前台重试。

## 摇晃计时（0.3.2）

连接支持 10 Hz 加速度和文字显示的设备，打开「作品 → 填入示例 → 摇晃计时」，点「运行」。晃一下开始，放稳后再晃一下定格，第三次从零开始。模拟 StickS3 可用「模拟摇晃」发送模拟加速度样本。顶部「停止」会结束整个作品。

- 模板有两个可编辑步骤，依次是「秒表 → 切换计时」和「显示文字 → 秒表时间」。摇晃阈值默认 0.35 g，防抖间隔默认 0.6 秒，可在触发条件里调整。
- 「添加动作 → 秒表」也可搭配按键和手动触发。「开始或继续」保留暂停前的累计值，「重置」停止并归零。保存作品仅保留配置。
- 计时由前台 App 完成，秒表在首步执行时以手机收到有效触发的时间为准。10 Hz 采样和无线延迟会影响实际测量，显示两位小数不代表 0.01 秒的测量精度。
- 即时屏幕在动作执行完后自动刷新秒数，等待设备回执后再安排下一次刷新。慢刷屏仅在执行显示动作时更新。进入后台、切换目标或断开会停止作品。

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
