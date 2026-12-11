# 阶段 D — 真实 Core Bluetooth 传输

实现文件：`ios/PocketLab/CoreBluetoothTransport.swift`。权限用途字符串在 `ios/PocketLab/Info.plist`；真实/模拟选择在 `LabAppModel.swift`。

实现内容：按自有 Service 过滤扫描；仅连接用户点选 UUID；Core Bluetooth 使用主队列；服务/characteristic 属性校验；通知订阅回调成功后向 Session 上报 connected，再由 Session 执行 device.info 握手。真实入口没有模拟 fallback。

每轮连接创建新的 CBCentralManager，旧 Central 回调按对象身份过滤；每轮 peripheral delegate 持有不可变 generation；Session 再校验一次连接代号。写入按 maximumWriteValueLength(.withResponse) 分片，上一片 didWrite 成功后才发下一片，单个写入 continuation 有独立 UUID 与三秒期限。取消、错误、超时、断链会结束 continuation 并清连接，不复用半帧。权限拒绝、蓝牙关闭、不支持分别上报明确状态。

实际构建：

```sh
xcodebuild -project PocketLab/ios/PocketLab.xcodeproj -scheme PocketLab \
  -destination 'generic/platform=iOS' \
  -derivedDataPath PocketLab/ios/.deviceDerivedData CODE_SIGNING_ALLOWED=NO build
```

首次和核心/UI集成后的无签名 arm64 iPhoneOS 构建均 **exit 0 / BUILD SUCCEEDED**，记录于 `ios-device-build.log`、`ios-device-build-final.log`。后续可访问性标识修正后的最终构建另列在汇总报告。只读对接审阅未发现明确的在途请求泄漏、旧代号串线或订阅顺序错误；审阅不是硬件证据。

验证边界：这些构建证明 API/类型/链接能通过 iOS SDK，不证明 Core Bluetooth 权限弹窗、射频传输、iPhone MTU、真机回调顺序或硬件执行。T02 的原生系统行为、H01–H03 都是 **NOT RUN**。没有在真机运行 App，没有签名证书，没有覆盖 StickS3 固件。
