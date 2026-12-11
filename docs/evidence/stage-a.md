# 阶段 A — 环境与验收冻结

2026-12-11，正式代码之前完成。完整读取 PocketLab_Codex_MVP.md。Git：当前目录不是仓库，没有 commit 可记录。原有源码、配置、测试、脚本和已有固件产物使用 baseline.sha256 固定；秘密文件只计算散列，不读取/输出内容。固定验收、协议、跨语言字节样本使用 specs/FROZEN.sha256。

实际环境：Apple Silicon arm64，macOS Darwin 25.2；Xcode 26.0.1 (17A400)，Swift 6.2；iPhoneOS / iPhoneSimulator SDK 26.0；已有项目内 PlatformIO Core 6.2.0、ESP32-S3 工具链及官方依赖缓存。新 App 最低 iOS 17。

实际执行：xcode-select -p、xcodebuild -version、swift --version、xcodebuild -showsdks 成功；.venv/bin/pio --version 成功；serial.tools.list_ports 退出 0，只见 Bluetooth/debug 端口，无 StickS3 USB 设备。没有打开串口。simctl 在沙箱内遇到 CoreSimulator 权限错误，后续用获准环境重试；签名与设备检查结果另记。

原项目是 sticks3-airmouse-v9，已有验收与凭据，不修改它；新内容全部置于 PocketLab/。不执行任何 upload/erase/write_flash 或改变实机分区操作。官方 StickS3 板级配置与现有一致：https://docs.m5stack.com/en/core/StickS3 。

假设：用户以后提供可签名的 iPhone 和愿意切换固件的 StickS3。当前阶段不以此阻塞软件实现。H01–H03 均 NOT RUN，必须另行实测。

后续完成的环境检查：提权只读 `xcrun simctl list devices available` 退出 0，iOS 26.0 runtime 可用（含 iPhone 17 Pro）；`xcrun devicectl list devices --timeout 10` 退出 0，曾配对 iPhone 15 unavailable；`security find-identity -v -p codesigning` 退出 0，0 valid identities。沙箱内 devicectl 曾超时，提权后取得上述真实状态。
